import AgentIPC
import Foundation
import SharedIPC

public enum RoutePolicy {
    public static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && path.utf8.count < 4096 && path == path.trimmingCharacters(in: .whitespacesAndNewlines)
            && path.rangeOfCharacter(
                from: CharacterSet(charactersIn: "*?[]{}").union(.controlCharacters).union(.illegalCharacters)) == nil
            && !path.unicodeScalars.contains { $0.properties.generalCategory == .format }
    }

    public static func validDomain(_ name: String) -> Bool {
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        return name.utf8.count <= 253 && labels.count >= 2 && labels.last!.contains(where: { $0.isLetter })
            && labels.allSatisfy { label in
                (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                    && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
            }
    }

    static func covers(_ suffix: String, _ host: String) -> Bool {
        let s = suffix.lowercased()
        return s == host || host.hasSuffix(s.hasPrefix(".") ? s : "." + s)
    }

    /// Keep the already sanitized session intact, including DNS, selectors, credentials and inbounds.
    /// Use the normal compiler for the compound rule only. Never resolve a supplied path as root.
    public static func overlay(_ lease: TemporaryRoute, on base: Data) throws -> Data {
        guard validPath(lease.executable), (1...16).contains(lease.domains.count),
            lease.domains.allSatisfy(validDomain),
            var root = try JSONSerialization.jsonObject(with: base) as? [String: Any],
            var route = root["route"] as? [String: Any], var rules = route["rules"] as? [[String: Any]],
            rules.count >= 3, rules[2]["ip_is_private"] as? Bool == true,
            (root["inbounds"] as? [[String: Any]])?.contains(where: { $0["type"] as? String == "tun" }) == true
        else { throw AgentError("unsupported_config") }
        let app = AppRule(
            id: lease.id, displayName: "Native MCP", matchType: .exactPath(lease.executable),
            target: .direct, domainSuffixes: lease.domains)
        let rule = try SingBoxConfigCompiler.temporaryDirectRule(app)
        // Existing compound rules keep priority. Conflicts are rejected in the GUI.
        let index =
            rules.indices.dropFirst(3).first { i in
                rules[i]["domain_suffix"] == nil || !rules[i].keys.contains(where: { $0.hasPrefix("process_") })
            } ?? rules.endIndex
        rules.insert(rule, at: index)
        route["rules"] = rules
        root["route"] = route
        return try JSONSerialization.data(withJSONObject: root, options: .sortedKeys)
    }
}

/// Wall time covers clock corrections and wake, ContinuousClock also bounds a clock rollback.
public struct RouteDeadline: Sendable {
    private let wall: Date
    private let continuous: ContinuousClock.Instant
    public init(expiresAt: Date, now: Date = Date(), start: ContinuousClock.Instant = .now) {
        wall = expiresAt
        continuous = start.advanced(by: .seconds(expiresAt.timeIntervalSince(now)))
    }
    /// The owner retains this task, never the stdio peer. A failed removal is
    /// retried until a confirmed replacement, a normal reload or a stop.
    public func schedule(removal: @escaping @Sendable () throws -> Void) -> Task<Void, Never> {
        Task.detached {
            while !Task.isCancelled {
                if expired() {
                    do {
                        try removal()
                        return
                    } catch { try? await Task.sleep(for: .seconds(1)) }
                } else {
                    try? await Task.sleep(until: min(continuous, .now + .seconds(1)), clock: .continuous)
                }
            }
        }
    }

    public func expired(now: Date = Date(), instant: ContinuousClock.Instant = .now) -> Bool {
        now >= wall || instant >= continuous
    }
}
