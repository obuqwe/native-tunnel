import AgentIPC
import Darwin
import Foundation
import SharedIPC

struct ExecutableIdentity: Equatable {
    let path: String
    let original: String
    let device: dev_t
    let inode: ino_t
    let changed: Int
    let nanos: Int
    let pid: Int32?
    let started: [UInt64]

    init(path input: String?, pid: Int32?) throws {
        self.pid = pid
        var processPath: String?
        if let pid {
            func birth() throws -> [UInt64] {
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout.size(ofValue: info))
                guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                    info.pbi_uid == getuid()
                else { throw AgentError("stale_pid") }
                return [info.pbi_start_tvsec, info.pbi_start_tvusec]
            }
            started = try birth()
            var bytes = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &bytes, 4096) > 0, try birth() == started else { throw AgentError("stale_pid") }
            processPath = bytes.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        } else {
            started = []
        }
        guard let raw = input ?? processPath, RoutePolicy.validPath(raw) else { throw AgentError("invalid_executable") }
        original = raw
        // Foundation may shorten /private/var to /var. Match the kernel's path.
        func canonical(_ value: String) throws -> String {
            guard let resolved = realpath(value, nil) else { throw AgentError("invalid_executable") }
            defer { free(resolved) }
            return String(cString: resolved)
        }
        path = try canonical(raw)
        if let processPath, try canonical(processPath) != path {
            throw AgentError("stale_pid")
        }
        var file = stat()
        guard RoutePolicy.validPath(path), lstat(path, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
            access(path, X_OK) == 0
        else { throw AgentError("invalid_executable") }
        device = file.st_dev
        inode = file.st_ino
        changed = file.st_ctimespec.tv_sec
        nanos = file.st_ctimespec.tv_nsec
    }

    func check() throws {
        let now = try Self(path: original, pid: pid)
        guard started == now.started else { throw AgentError("stale_pid") }
        guard now == self else { throw AgentError("file_changed") }
    }
}

/// Read the actual ordered compiler output. Never send rule payloads or tags to a client.
public struct AgentRoutes {
    private let rules: [[String: Any]]
    private let final: String
    private let types: [String: String]
    private let defaults: [String: String]
    private let selectors: [String: [String]]

    public init(compiled: Data) {
        let root = try? JSONSerialization.jsonObject(with: compiled) as? [String: Any]
        let route = root?["route"] as? [String: Any]
        rules = route?["rules"] as? [[String: Any]] ?? []
        final = route?["final"] as? String ?? ""
        var preferred = [String: String]()
        var tags = [String: String]()
        var groups = [String: [String]]()
        for key in ["outbounds", "endpoints"] {
            for item in root?[key] as? [[String: Any]] ?? [] {
                guard let tag = item["tag"] as? String, let type = item["type"] as? String else { continue }
                preferred[tag] = item["default"] as? String
                tags[tag] = type
                groups[tag] = item["outbounds"] as? [String]
            }
        }
        defaults = preferred
        types = tags
        selectors = groups
    }

    private func terminal(_ tag: String) -> String? {
        switch types[tag] {
        case "direct": return "direct"
        case "block": return "blocked"
        case "vless", "vmess", "trojan", "shadowsocks", "wireguard", "socks", "http", "ssh",
            "tuic", "hysteria", "hysteria2", "anytls", "shadowtls", "masque":
            return "vpn"
        default: return nil
        }
    }

    func observed(_ chains: [String]) -> String? {
        let terminals = chains.compactMap(terminal)
        guard terminals.count == 1, chains.allSatisfy({ terminal($0) != nil || selectors[$0] != nil })
        else { return nil }
        return terminals.first
    }

    private func expected(_ tag: String, depth: Int = 0) -> String {
        if let result = terminal(tag) { return result }
        guard depth < 5, let members = selectors[tag], !members.isEmpty else { return "unknown" }
        if let preferred = defaults[tag] { return expected(preferred, depth: depth + 1) }
        let routes = Set(members.map { expected($0, depth: depth + 1) })
        return routes.count == 1 ? routes.first! : "unknown"
    }

    struct Match {
        let rule: String
        let route: String
        let conflict: Bool
    }

    func match(_ path: String, _ domain: String?, planning: Bool = false) -> Match {
        let unknown = Match(rule: "conditional", route: "unknown", conflict: true)
        guard !rules.isEmpty else { return unknown }
        for (index, rule) in rules.enumerated() {
            if ["sniff", "hijack-dns"].contains(rule["action"] as? String ?? "") || rule["ip_is_private"] != nil {
                continue
            }
            func list(_ key: String) -> [String] { rule[key] as? [String] ?? [] }
            if rule["inbound"] != nil && !list("inbound").contains("tun-in") { continue }
            if rule["process_path"] != nil && !list("process_path").contains(path) { continue }
            if rule["process_name"] != nil && !list("process_name").contains((path as NSString).lastPathComponent) {
                continue
            }
            if rule["process_path_regex"] != nil
                && !list("process_path_regex").contains(where: {
                    path.range(of: $0, options: .regularExpression) != nil
                })
            {
                continue
            }
            if rule["rule_set"] != nil || rule["ip_cidr"] != nil || rule["port"] != nil || rule["port_range"] != nil {
                return unknown
            }
            if rule["domain_regex"] != nil || rule["domain_keyword"] != nil {
                guard !planning, let domain else { return unknown }
                if !list("domain_regex").contains(where: { domain.range(of: $0, options: .regularExpression) != nil })
                    && !list("domain_keyword").contains(where: { domain.contains($0) })
                {
                    continue
                }
            }
            if rule["domain"] != nil || rule["domain_suffix"] != nil {
                guard let domain else { return unknown }
                if planning && list("domain").contains(where: { RoutePolicy.covers(domain, $0.lowercased()) }) {
                    return unknown
                }
                if !list("domain_suffix").contains(where: { RoutePolicy.covers($0, domain) })
                    && !list("domain").contains(where: { $0.lowercased() == domain })
                {
                    if planning
                        && list("domain_suffix").contains(where: { RoutePolicy.covers(domain, $0.lowercased()) })
                    {
                        return unknown
                    }
                    continue
                }
            }
            let target = rule["action"] as? String == "reject" ? "blocked" : expected(rule["outbound"] as? String ?? "")
            return Match(rule: "route.rules[\(index)]", route: target, conflict: target != "direct")
        }
        let target = expected(final)
        return Match(rule: "route.final", route: target, conflict: target == "blocked")
    }
}

struct RouteEvidence {
    let routes: AgentRoutes
    let path: String
    let domains: [String]
    var seen: Set<String>
    var found = [String: Set<String>]()
    var times = [String: Date]()
    var ambiguous = Set<String>()
    var missingHost = false

    mutating func record(_ snapshot: [ClashConnection], at date: Date) {
        // macOS sing-box can annotate the executable with the local account name.
        // Match only the exact path or its exact current-user annotation.
        let annotated = path + " (" + NSUserName() + ")"
        for c in snapshot where !c.id.isEmpty && seen.insert(c.id).inserted {
            guard c.metadata.processPath == path || c.metadata.processPath == annotated else { continue }
            guard let host = c.metadata.host?.lowercased(), RoutePolicy.validDomain(host) else {
                missingHost = true
                continue
            }
            for d in domains where RoutePolicy.covers(d, host) {
                guard let route = routes.observed(c.chains) else {
                    ambiguous.insert(d)
                    continue
                }
                found[d, default: []].insert(route)
                times[d] = date
            }
        }
    }

    func results() -> [[String: Any]] {
        domains.map { domain in
            var result: [String: Any] = ["domain": domain, "source": "sing-box/clash/connections"]
            if let set = found[domain], let date = times[domain], !ambiguous.contains(domain) {
                let route = set.count > 1 ? "mixed" : set.first!
                result["observedRoute"] = route
                result["status"] = route
                result["observedAt"] = date.ISO8601Format()
                result["reason"] = "process_host_chain"
            } else {
                result["status"] = "unknown"
                result["reason"] =
                    ambiguous.contains(domain)
                    ? "ambiguous_chain" : (missingHost ? "missing_host" : "no_matching_connection")
            }
            return result
        }
    }
}
