import AgentIPC
import Foundation
import SharedIPC

public struct AgentState {
    public let enabled: Bool
    public let routingMode: RoutingMode
    public let mode: TunnelMode
    public let running: Bool
    public let version: UUID?
    public let revision: UUID
    public let lease: TemporaryRoute?
    public let routes: AgentRoutes?
    public let limited: Bool
    public let uncertain: Bool

    public init(
        enabled: Bool, mode: TunnelMode, routingMode: RoutingMode, running: Bool, version: UUID?, revision: UUID,
        lease: TemporaryRoute?, routes: AgentRoutes?, limited: Bool, uncertain: Bool
    ) {
        self.enabled = enabled
        self.routingMode = routingMode
        self.mode = mode
        self.running = running
        self.version = version
        self.revision = revision
        self.lease = lease
        self.routes = routes
        self.limited = limited
        self.uncertain = uncertain
    }
}

public enum AgentApproval { case deny, once, repeatScope }

@MainActor
public protocol AgentHost: AnyObject {
    var agentState: AgentState { get }
    func agentConnections() async throws -> [ClashConnection]
    func approve(path: String, pid: Int32?, domains: [String], seconds: Int) -> AgentApproval
    func changeRoute(_ request: DaemonRequest) async throws
    func audit(_ message: String)
}

@MainActor
public final class AgentService {
    private struct Plan {
        let owner: UUID
        let identity: ExecutableIdentity
        let domains: [String]
        let ttl: Int
        let version: UUID
        let revision: UUID
        let created = ContinuousClock.now
        var applied: UUID?

        func permits(_ other: Plan) -> Bool {
            identity == other.identity && domains == other.domains && ttl >= other.ttl
        }
    }

    private var plans = [UUID: Plan]()
    private var grant: Plan?
    private var busy = false
    private let warning = "All processes at this path, including shared AVDs and apps. Reload interrupts connections."

    public init() {}

    public func resetPermissions() {
        grant = nil
        // Revoking future approvals must not lose the identity of a live lease.
        plans = plans.filter { $0.value.applied != nil }
    }

    public func handle(_ call: AgentCall, host: AgentHost) async -> AgentReply {
        do {
            guard host.agentState.enabled else { throw AgentError("integration_disabled") }
            let args = try call.validated()
            switch call.tool {
            case .routeInspect, .routeVerify:
                return try await observe(call, args, host)
            case .bypassPlan:
                return try preview(call, args, host)
            case .bypassApply, .bypassRevert:
                guard !busy else { throw AgentError("busy") }
                busy = true
                defer { busy = false }
                if call.tool == .bypassApply {
                    return try await apply(try id(args, "planId"), call.owner, host)
                }
                let requested = try id(args, "leaseId")
                let state = host.agentState
                guard !state.uncertain, state.running, state.mode == .tun else { throw AgentError("state_unconfirmed") }
                guard let lease = state.lease, lease.id == requested else {
                    return AgentReply(["status": "already_expired"])
                }
                guard lease.owner == call.owner else { throw AgentError("not_owner") }
                try await host.changeRoute(.removeTemporary(requested))
                guard host.agentState.lease == nil, !host.agentState.uncertain, host.agentState.running
                else { throw AgentError("state_unconfirmed") }
                return AgentReply(["status": "reverted"])
            }
        } catch let error as AgentError {
            if call.tool == .bypassApply || call.tool == .bypassRevert {
                host.audit("\(call.tool.rawValue) · \(error.code)")
            }
            return .error(error.code)
        } catch { return .error("state_unconfirmed") }
    }

    private func id(_ args: [String: Any], _ key: String) throws -> UUID {
        guard let raw = args[key] as? String, let value = UUID(uuidString: raw) else {
            throw AgentError("invalid_arguments")
        }
        return value
    }

    private func identity(_ args: [String: Any]) throws -> ExecutableIdentity {
        try ExecutableIdentity(path: args["executable"] as? String, pid: (args["pid"] as? NSNumber)?.int32Value)
    }

    private func preview(_ call: AgentCall, _ args: [String: Any], _ host: AgentHost) throws -> AgentReply {
        let state = host.agentState
        let file = try identity(args)
        let domains = (args["domainSuffixes"] as? [String] ?? []).map { $0.lowercased() }.sorted()
        guard !domains.isEmpty, domains.allSatisfy(RoutePolicy.validDomain) else { throw AgentError("invalid_domain") }
        guard state.mode == .tun else { throw AgentError("system_proxy_unsupported") }
        guard state.running else { throw AgentError("vpn_inactive") }
        guard !state.limited, !state.uncertain, let version = state.version, let routes = state.routes else {
            throw AgentError("tun_unavailable")
        }
        let ttl = args["ttlSeconds"] as? Int ?? 900
        let plan = Plan(
            owner: call.owner, identity: file, domains: domains, ttl: ttl, version: version, revision: state.revision)
        let matches = domains.map { match(state, routes, file.path, $0, planning: true) }
        let direct = matches.allSatisfy { $0.route == "direct" }
        var conflicts = matches.filter(\.conflict).map(\.rule)
        if !direct && matches.contains(where: { $0.route == "direct" }) { conflicts.append("partial_direct") }
        if !direct && state.lease != nil { conflicts.append("active_lease") }
        var result: [String: Any] = [
            "executable": file.path, "domainSuffixes": domains, "ttlSeconds": ttl,
            "configVersion": state.revision.uuidString, "target": "direct", "warning": warning,
            "conflicts": conflicts, "requiresApproval": !direct && grant?.permits(plan) != true,
            "expectedRoutes": matches.map(\.route),
        ]
        if direct {
            result["status"] = "already_direct"
        } else if !conflicts.isEmpty {
            result["status"] = "conflict"
        } else {
            plans = plans.filter {
                $0.value.created.duration(to: .now) < .seconds(120)
                    || $0.value.applied == state.lease?.id && state.lease != nil
            }
            guard plans.count < 64 else { throw AgentError("busy") }
            let key = UUID()
            plans[key] = plan
            result["planId"] = key.uuidString
            result["status"] = "planned"
        }
        return AgentReply(result)
    }

    private func match(
        _ state: AgentState, _ routes: AgentRoutes, _ path: String, _ domain: String?,
        planning: Bool = false
    ) -> AgentRoutes.Match {
        if let domain, state.lease?.covers(path: path, domain: domain) == true {
            return .init(rule: "temporary", route: "direct", conflict: false)
        }
        return routes.match(path, domain, planning: planning)
    }

    private func apply(_ key: UUID, _ owner: UUID, _ host: AgentHost) async throws -> AgentReply {
        guard let plan = plans[key], owner == plan.owner else { throw AgentError("stale_plan") }
        if let applied = plan.applied {
            let state = host.agentState
            guard let active = state.lease, active.id == applied, active.owner == owner,
                !state.uncertain, !state.limited, state.version == plan.version, state.mode == .tun,
                state.running, active.expiresAt > Date()
            else { throw AgentError("stale_plan") }
            do { try plan.identity.check() } catch {
                try await host.changeRoute(.removeTemporary(active.id))
                throw error
            }
            return appliedReply(active)
        }
        if !host.agentState.uncertain, host.agentState.running, let active = host.agentState.lease,
            plan.domains.allSatisfy({ active.covers(path: plan.identity.path, domain: $0) })
        {
            try plan.identity.check()
            return AgentReply(["status": "already_direct"])
        }
        func recheck() throws {
            let state = host.agentState
            guard state.enabled, state.running, !state.uncertain, !state.limited, state.mode == .tun,
                state.version == plan.version, state.revision == plan.revision, state.lease == nil,
                plans[key] != nil, plan.created.duration(to: .now) < .seconds(120)
            else { throw AgentError("stale_plan") }
            try plan.identity.check()
        }
        try recheck()
        if grant?.permits(plan) != true {
            switch host.approve(
                path: plan.identity.path, pid: plan.identity.pid, domains: plan.domains, seconds: plan.ttl)
            {
            case .deny:
                plans[key] = nil
                throw AgentError("approval_denied")
            case .repeatScope:
                try recheck()
                grant = plan
            case .once: break
            }
        }
        try recheck()
        let lease = TemporaryRoute(
            id: UUID(), owner: owner, executable: plan.identity.path, domains: plan.domains,
            expiresAt: Date().addingTimeInterval(Double(plan.ttl)))
        plans[key]?.applied = lease.id
        do {
            try await host.changeRoute(.applyTemporary(plan.version, lease))
            let state = host.agentState
            guard state.lease == lease, !state.uncertain, state.running, state.enabled,
                state.version == plan.version, !state.limited, lease.expiresAt > Date()
            else { throw AgentError("state_unconfirmed") }
            try plan.identity.check()
        } catch {
            // The daemon may have accepted the lease even if the reply was lost.
            // Compare both identifiers after status refresh. The daemon checks the ID
            // again under its lifecycle lock, so a newer user's rule cannot be removed.
            if let active = host.agentState.lease, active.id == lease.id, active.owner == owner {
                try await host.changeRoute(.removeTemporary(lease.id))
                guard host.agentState.lease == nil, host.agentState.running else {
                    throw AgentError("state_unconfirmed")
                }
            }
            throw error
        }
        return appliedReply(lease)
    }

    private func appliedReply(_ lease: TemporaryRoute) -> AgentReply {
        AgentReply([
            "leaseId": lease.id.uuidString, "expiresAt": lease.expiresAt.ISO8601Format(),
            "status": "applied_unverified",
        ])
    }

    private func observe(_ call: AgentCall, _ args: [String: Any], _ host: AgentHost) async throws -> AgentReply {
        let state = host.agentState
        let inspect = call.tool == .routeInspect
        let domain = (args["domain"] as? String)?.lowercased()
        if let domain, !RoutePolicy.validDomain(domain) { throw AgentError("invalid_domain") }
        let file: ExecutableIdentity
        let domains: [String]
        if args["leaseId"] != nil {
            let key = try id(args, "leaseId")
            guard let lease = state.lease, lease.id == key, lease.expiresAt > Date(), lease.owner == call.owner,
                let plan = plans.values.first(where: { $0.applied == key })
            else { throw AgentError("invalid_lease") }
            file = plan.identity
            try file.check()
            domains = domain.map { [$0] } ?? lease.domains
            if let domain, !lease.domains.contains(where: { RoutePolicy.covers($0, domain) }) {
                throw AgentError("invalid_domain")
            }
        } else {
            file = try identity(args)
            domains = domain.map { [$0] } ?? []
        }
        let tun = state.mode == .tun && state.running && !state.uncertain
        var result: [String: Any] = [
            "executable": file.path, "mode": state.mode.rawValue, "tunAvailable": tun,
            "warning": warning, "status": "unknown",
        ]
        result["routingMode"] = state.routingMode.rawValue
        if inspect {
            let prediction = state.routes.map { match(state, $0, file.path, domain) }
            result["expectedRoute"] = tun ? prediction?.route ?? "unknown" : "unknown"
            result["rule"] = tun ? prediction?.rule ?? "unknown" : "unknown"
        }
        func unavailable(_ reason: String) -> AgentReply {
            result["reason"] = reason
            result["results"] = domains.map { ["domain": $0, "status": "unknown", "reason": reason] }
            return AgentReply(result)
        }
        guard tun, let routes = state.routes, !domains.isEmpty else {
            if state.mode != .tun { return unavailable("system_proxy_unsupported") }
            return unavailable(!tun || state.routes == nil ? "tun_unavailable" : "domain_required")
        }
        let start = Date()
        let deadline = ContinuousClock.now.advanced(by: .seconds(args["windowSeconds"] as? Int ?? 5))
        var evidence = RouteEvidence(routes: routes, path: file.path, domains: domains, seen: [])
        do {
            let baseline = try await host.agentConnections()
            if inspect {
                evidence.record(baseline, at: Date())
            } else {
                evidence.seen = Set(baseline.map(\.id))
                while ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(180))
                    if ContinuousClock.now >= deadline { break }
                    guard host.agentState.enabled else { throw AgentError("integration_disabled") }
                    let snapshot = try await host.agentConnections()
                    if ContinuousClock.now < deadline { evidence.record(snapshot, at: Date()) }
                }
            }
        } catch let error as AgentError { throw error } catch { return unavailable("observation_unavailable") }
        try file.check()
        let current = host.agentState
        guard current.enabled, !current.uncertain, current.running, current.version == state.version,
            current.revision == state.revision, current.lease == state.lease,
            current.lease.map({ $0.expiresAt > Date() }) ?? true
        else { throw AgentError("state_changed") }
        let observations = evidence.results()
        result["startedAt"] = start.ISO8601Format()
        result["endedAt"] = Date().ISO8601Format()
        result["results"] = observations
        if observations.count == 1 {
            result.merge(observations[0]) { _, new in new }
        } else {
            result["status"] = "per_domain"
        }
        return AgentReply(result)
    }
}

extension TemporaryRoute {
    fileprivate func covers(path: String, domain: String) -> Bool {
        executable == path && expiresAt > Date() && domains.contains { RoutePolicy.covers($0, domain) }
    }
}
