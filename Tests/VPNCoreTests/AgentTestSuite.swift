import AgentIPC
import Darwin
import Foundation
import SharedIPC
import VPNCore

private func profile(rules: [AppRule] = []) throws -> Data {
    let node = ServerNode(name: "private-node", proto: .socks, server: "127.0.0.1", port: 1081)
    let sub = Subscription(name: "private-subscription", nodes: [node])
    var config = NativeVPNConfig(
        subscriptions: [sub], activeGlobalTarget: .subscriptionSelect(subscriptionID: sub.id),
        appRules: rules, ruleSets: [])
    config.settings.routingMode = .global
    config.settings.tunnelMode = .tun
    return try SingBoxConfigCompiler.compile(
        config: config, clashAPISecret: "private-test-value",
        cacheFilePath: "/tmp/unused", ruleSetsDirectory: "/tmp"
    ).jsonData
}

func runAgentTests(_ t: TestRunner) {
    t.test("Agent · invalid hostnames, masks and empty scope fail closed") {
        for name in ["", "*.test", ".test", "example", "1.1.1.1", "x..test", "x.test/path", "example.test:80"] {
            try t.expect(!RoutePolicy.validDomain(name), name)
        }
        try t.expect(!RoutePolicy.validPath("/private/tmp/*"))
        let lease = TemporaryRoute(id: UUID(), owner: UUID(), executable: "/bin/sh", domains: [], expiresAt: .now)
        let base = try profile()
        try t.expect((try? RoutePolicy.overlay(lease, on: base)) == nil)
    }

    t.test("Agent · overlay only changes route.rules and preserves DNS and permanent profile") {
        let path = "/bin/sh"
        let base = try profile()
        let lease = TemporaryRoute(
            id: UUID(), owner: UUID(), executable: path, domains: ["example.test"], expiresAt: .now)
        let data = try RoutePolicy.overlay(lease, on: base)
        let original = try JSONSerialization.jsonObject(with: base) as! [String: Any]
        var active = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var route = active["route"] as! [String: Any]
        var rules = route["rules"] as! [[String: Any]]
        let added = rules.remove(at: 3)
        try t.expectEqual(added["process_path"] as? [String], [path])
        try t.expectEqual(added["domain_suffix"] as? [String], ["example.test"])
        try t.expectEqual(added["outbound"] as? String, "direct")
        try t.expectEqual(added.count, 3)
        route["rules"] = rules
        active["route"] = route
        try t.expect((active as NSDictionary).isEqual(to: original))
    }

    t.test("Agent · deadline fires without polling from an agent and retries an unconfirmed removal") {
        let triggered = DispatchSemaphore(value: 0)
        let retry = DispatchSemaphore(value: 0)
        retry.signal()
        let timer = RouteDeadline(expiresAt: Date().addingTimeInterval(0.1)).schedule {
            if retry.wait(timeout: .now()) == .success { throw AgentError("unconfirmed") }
            triggered.signal()
        }
        defer { timer.cancel() }
        try t.expect(triggered.wait(timeout: .now() + 3) == .success)
    }

    t.test("Agent · expiry independent of GUI/agent, sleep and wall-clock rollback") {
        let now = Date()
        let start = ContinuousClock.now
        let ttl = RouteDeadline(expiresAt: now.addingTimeInterval(900), now: now, start: start)
        try t.expect(!ttl.expired(now: now, instant: start))
        try t.expect(ttl.expired(now: now.addingTimeInterval(950), instant: start))
        try t.expect(ttl.expired(now: now.addingTimeInterval(-3600), instant: start.advanced(by: .seconds(901))))
    }
}

/// Isolated integration peer. No AppViewModel, config store, installed daemon or system settings.
@MainActor
private final class Fixture: AgentHost {
    let service = AgentService()
    let scenario: String
    let base: Data
    let routes: AgentRoutes
    let version = UUID()
    var revision = UUID()
    var lease: TemporaryRoute?
    var uncertain = false
    var approvals = 0
    var sample = 0
    var loopbackPort: Int?

    init(_ scenario: String) throws {
        self.scenario = scenario
        if scenario == "loopback" { loopbackPort = Int(CommandLine.arguments[4]) }
        let rule = AppRule(
            enabled: scenario != "disabled_rule", displayName: "user", matchType: .exactPath("/bin/sh"),
            target: scenario == "existing" ? .direct : .block, domainSuffixes: ["example.test"])
        base = try profile(rules: ["existing", "conflict", "disabled_rule"].contains(scenario) ? [rule] : [])
        if scenario == "chains" {
            routes = AgentRoutes(
                compiled: Data(
                    #"{"route":{"rules":[{"action":"sniff"}],"final":"node"},"outbounds":[{"type":"direct","tag":"direct"},{"type":"socks","tag":"node"},{"type":"block","tag":"block"}]}"#
                        .utf8))
        } else {
            routes = AgentRoutes(compiled: base)
        }
    }

    var agentState: AgentState {
        AgentState(
            enabled: scenario != "disabled", mode: scenario == "proxy" ? .systemProxy : .tun, routingMode: .global,
            running: true, version: version, revision: revision, lease: lease,
            routes: routes, limited: false, uncertain: uncertain)
    }

    func approve(path: String, pid: Int32?, domains: [String], seconds: Int) -> AgentApproval {
        approvals += 1
        if scenario == "grant" { return approvals == 1 ? .repeatScope : .deny }
        if scenario == "stale" { revision = UUID() }
        return scenario == "deny" ? .deny : .once
    }

    func changeRoute(_ request: DaemonRequest) async throws {
        switch request {
        case .applyTemporary(_, let rule):
            guard lease == nil else { throw AgentError("duplicate") }
            let active = try RoutePolicy.overlay(rule, on: base)
            if let output = CommandLine.arguments.dropFirst(3).first {
                try active.write(to: URL(fileURLWithPath: output + "/active.json"))
                try base.write(to: URL(fileURLWithPath: output + "/base.json"))
            }
            if scenario == "failed" { throw AgentError("reload_failed") }
            lease = rule
            switch scenario {
            case "lost_reply": throw AgentError("state_unconfirmed")
            case "edit_during_reload": uncertain = true
            case "different_lease":
                lease = TemporaryRoute(
                    id: UUID(), owner: UUID(), executable: rule.executable,
                    domains: rule.domains, expiresAt: rule.expiresAt)
                throw AgentError("state_unconfirmed")
            case "clear_grant": service.resetPermissions()
            default: break
            }
        case .removeTemporary(let id):
            if scenario == "rollback_failed" { throw AgentError("state_unconfirmed") }
            if scenario == "different_lease" { throw AgentError("unexpected_removal") }
            if lease?.id == id {
                lease = nil
                uncertain = false
            }
        default: throw AgentError("unexpected_request")
        }
        revision = UUID()
    }

    func agentConnections() async throws -> [ClashConnection] {
        if scenario == "no_snapshot" { throw URLError(.timedOut) }
        if let port = loopbackPort {
            let client = ClashAPIClient(port: port, secret: "")
            return try await client.fetchConnections(timeout: 1).connections
        }
        sample += 1
        let metadata = ClashConnectionMetadata(host: "www.example.test", processPath: "/bin/sh")
        var rows = [
            ClashConnection(id: "old", metadata: metadata, chains: ["direct"]),
            ClashConnection(
                id: "secret-id-\(sample)", metadata: .init(host: "foreign.test", processPath: "/private/other"),
                chains: ["direct"], rulePayload: "sensitive"),
        ]
        if sample > 1, scenario == "chains" {
            for (host, tag) in [
                ("vpn.test", "node"), ("mixed.test", "node"), ("mixed.test", "direct"),
                ("block.test", "block"), ("notexample.test", "direct"),
            ] {
                rows.append(
                    ClashConnection(id: host + tag, metadata: .init(host: host, processPath: "/bin/sh"), chains: [tag]))
            }
        }
        if sample > 1, scenario == "reset" || scenario == "ambiguous" {
            rows.append(
                ClashConnection(
                    id: "new", metadata: metadata, chains: scenario == "reset" ? ["direct"] : ["direct", "other"]))
        }
        return rows
    }

    func audit(_ message: String) {}
}

@MainActor
func serveAgentFixture(_ scenario: String) async throws -> Never {
    let fixture = try Fixture(scenario)
    try AgentChannel.listen { call in await fixture.service.handle(call, host: fixture) }
    FileHandle.standardOutput.write(Data("ready\n".utf8))
    while true { try await Task.sleep(for: .seconds(60)) }
}
