import Darwin
import Foundation

enum KillSwitchError: Error, LocalizedError, Sendable {
    case invalidTunInterface(String)
    case ruleSetTooLarge(Int)
    case pfctlFailed(action: String, detail: String)
    case missingEnableToken(String)

    var errorDescription: String? {
        switch self {
        case .invalidTunInterface(let value):
            return "Invalid TUN interface name for Kill Switch: \(value)"
        case .ruleSetTooLarge(let bytes):
            return "Kill Switch ruleset (\(bytes) bytes) exceeds the 512 KiB safety limit"
        case .pfctlFailed(let action, let detail):
            return "pfctl failed to \(action): \(detail)"
        case .missingEnableToken(let output):
            return "pfctl -E did not return an enable token: \(output)"
        }
    }

    var errorCode: String {
        switch self {
        case .invalidTunInterface, .ruleSetTooLarge:
            return "invalid_configuration"
        case .pfctlFailed, .missingEnableToken:
            return "kill_switch_error"
        }
    }
}

private final class ResolutionStore: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: [String]] = [:]

    func set(_ addresses: [String], for host: String) {
        guard !addresses.isEmpty else { return }
        lock.lock()
        values[host] = addresses
        lock.unlock()
    }

    func snapshot() -> [String: [String]] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private final class ResolutionWorkQueue: @unchecked Sendable {
    private let lock = NSLock()
    private let hosts: [String]
    private var nextIndex = 0

    init(hosts: [String]) {
        self.hosts = hosts
    }

    func next() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard nextIndex < hosts.count else { return nil }
        let host = hosts[nextIndex]
        nextIndex += 1
        return host
    }
}

/// Owns the isolated macOS `pf` anchor used for TUN Kill Switch filtering.
///
/// The stock `/etc/pf.conf` only evaluates anchors beneath `com.apple/*`, so
/// loading `com.apple/nativevpn.killswitch` activates the rules without ever
/// modifying or reloading the system pf configuration.
final class KillSwitchManager: @unchecked Sendable {
    static let anchorName = "com.apple/nativevpn.killswitch"

    private static let pfctlExecutable = "/sbin/pfctl"
    private static let maxAllowedHosts = 2_048
    private static let maxResolvedAddresses = 4_096
    private static let maxRuleBytes = 512 * 1024
    private static let resolutionCacheCapacity = 4_096
    private static let resolutionCacheTTL: TimeInterval = 300
    private static let resolutionTimeout: TimeInterval = 2.5
    private static let resolutionWorkerCount = 8
    private static let pfctlTimeout: TimeInterval = 5

    private struct CachedResolution {
        let addresses: [String]
        let resolvedAt: Date
    }

    private let commandLock = NSLock()
    private let stateLock = NSLock()
    private let log: @Sendable (String) -> Void

    private var active = false
    private var enableToken: UInt64?
    private var resolutionCache: [String: CachedResolution] = [:]

    init(log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.log = log
    }

    var isActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return active
    }

    /// Clears an anchor left behind by an unclean daemon exit so a restarted
    /// daemon never strands the user with stale filtering rules.
    func cleanupStaleAnchor() {
        commandLock.lock()
        defer { commandLock.unlock() }

        let flush = runPFCTL(["-q", "-a", Self.anchorName, "-F", "all"])
        guard !flush.succeeded, !Self.indicatesPFNotEnabled(flush) else {
            return
        }
        log(
            "warning: failed to clear stale Kill Switch anchor: "
                + Self.diagnostic(flush)
        )
    }

    /// Atomically loads and enables the Kill Switch anchor.
    ///
    /// Hostnames are resolved to literal addresses first, and every address is
    /// re-validated and canonicalized with `inet_pton`/`inet_ntop`.
    func enable(tunInterface: String, allowedHosts: [String]) throws {
        let interface = tunInterface
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidTunInterface(interface) else {
            throw KillSwitchError.invalidTunInterface(tunInterface)
        }

        commandLock.lock()
        defer { commandLock.unlock() }

        let allowedIPs = resolvedAllowedAddresses(for: allowedHosts)
        let rules = Self.buildRules(
            tunInterface: interface,
            allowedIPs: allowedIPs
        )
        let rulesData = Data(rules.utf8)
        guard rulesData.count <= Self.maxRuleBytes else {
            throw KillSwitchError.ruleSetTooLarge(rulesData.count)
        }

        let load = runPFCTL(
            ["-q", "-a", Self.anchorName, "-f", "-"],
            stdinData: rulesData
        )
        guard load.succeeded else {
            throw KillSwitchError.pfctlFailed(
                action: "load anchor \(Self.anchorName)",
                detail: Self.diagnostic(load)
            )
        }

        stateLock.lock()
        let hasEnableToken = enableToken != nil
        stateLock.unlock()

        if !hasEnableToken {
            let enableResult = runPFCTL(["-E"])
            guard enableResult.succeeded else {
                _ = runPFCTL(["-q", "-a", Self.anchorName, "-F", "all"])
                throw KillSwitchError.pfctlFailed(
                    action: "enable pf",
                    detail: Self.diagnostic(enableResult)
                )
            }
            guard let parsedToken = Self.parseEnableToken(
                from: enableResult.output
            ) else {
                _ = runPFCTL(["-q", "-a", Self.anchorName, "-F", "all"])
                throw KillSwitchError.missingEnableToken(enableResult.output)
            }
            stateLock.lock()
            enableToken = parsedToken
            stateLock.unlock()
        }

        stateLock.lock()
        active = true
        stateLock.unlock()

        log(
            "Kill Switch enabled: tun=\(interface), "
                + "allowed_ip_count=\(allowedIPs.count)"
        )
    }

    /// Flushes the anchor and releases this daemon's pf enable reference.
    /// Returns `true` when the anchor is no longer active.
    @discardableResult
    func disable(reason: String) -> Bool {
        commandLock.lock()
        defer { commandLock.unlock() }

        let flush = runPFCTL(["-q", "-a", Self.anchorName, "-F", "all"])
        let cleared = flush.succeeded || Self.indicatesPFNotEnabled(flush)

        stateLock.lock()
        let token = enableToken
        stateLock.unlock()

        if let token {
            let release = runPFCTL(["-X", String(token)])
            if !release.succeeded {
                log(
                    "warning: failed to release pf enable token: "
                        + Self.diagnostic(release)
                )
            }
        }

        stateLock.lock()
        enableToken = nil
        resolutionCache.removeAll(keepingCapacity: false)
        if cleared {
            active = false
        }
        stateLock.unlock()

        if cleared {
            log("Kill Switch disabled (\(reason))")
        } else {
            log(
                "warning: failed to clear Kill Switch anchor: "
                    + Self.diagnostic(flush)
            )
        }
        return cleared
    }

    /// Pure rule generator. Invalid interface names and non-IP entries are
    /// dropped, and every emitted address is canonicalized through `inet_pton`.
    static func buildRules(
        tunInterface: String,
        allowedIPs: [String]
    ) -> String {
        var lines = [
            "pass quick on lo0 all",
        ]

        if let validInterface = validatedTunInterface(tunInterface) {
            lines.append("pass quick on \(validInterface) all")
        }

        lines.append(contentsOf: [
            "pass quick to { 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255/32 }",
            "pass quick inet6 to { ::1/128, fc00::/7, fe80::/10, ff00::/8 }",
            "pass quick proto udp from any port 68 to any port 67",
            "pass quick proto udp from any port 67 to any port 68",
        ])

        var seenAddresses = Set<String>()
        for rawAddress in allowedIPs {
            guard seenAddresses.count < maxResolvedAddresses,
                  let address = canonicalIPAddress(rawAddress),
                  seenAddresses.insert(address).inserted else {
                continue
            }
            lines.append("pass quick to \(address) user root")
        }

        lines.append("block drop out quick all")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Address Resolution & Validation

    private func resolvedAllowedAddresses(
        for rawHosts: [String]
    ) -> [String] {
        var literalAddresses: [String] = []
        var hostnames: [String] = []
        var seenAddresses = Set<String>()
        var seenHosts = Set<String>()

        for rawHost in rawHosts.prefix(Self.maxAllowedHosts) {
            let normalized = Self.normalizedHostInput(rawHost)
            guard !normalized.isEmpty else { continue }

            if let address = Self.canonicalIPAddress(normalized) {
                if seenAddresses.insert(address).inserted {
                    literalAddresses.append(address)
                }
                continue
            }

            guard let hostname = Self.normalizedHostname(normalized),
                  seenHosts.insert(hostname).inserted else {
                continue
            }
            hostnames.append(hostname)
        }

        stateLock.lock()
        let cacheSnapshot = resolutionCache
        let killSwitchWasActive = active
        stateLock.unlock()

        let now = Date()
        var hostResults: [String: [String]] = [:]
        var hostsToResolve: [String] = []

        for hostname in hostnames {
            if let cached = cacheSnapshot[hostname],
               !cached.addresses.isEmpty {
                hostResults[hostname] = cached.addresses
                let cacheExpired = now.timeIntervalSince(cached.resolvedAt)
                    >= Self.resolutionCacheTTL
                if !killSwitchWasActive, cacheExpired {
                    hostsToResolve.append(hostname)
                }
            } else {
                hostsToResolve.append(hostname)
            }
        }

        let resolved = Self.resolveHostnames(hostsToResolve)
        var cacheUpdates: [String: CachedResolution] = [:]
        for hostname in hostsToResolve {
            guard let addresses = resolved[hostname],
                  !addresses.isEmpty else {
                continue
            }
            hostResults[hostname] = addresses
            cacheUpdates[hostname] = CachedResolution(
                addresses: addresses,
                resolvedAt: now
            )
        }

        if !cacheUpdates.isEmpty {
            stateLock.lock()
            for (hostname, resolution) in cacheUpdates {
                resolutionCache[hostname] = resolution
            }
            if resolutionCache.count > Self.resolutionCacheCapacity {
                let newest = resolutionCache
                    .sorted { $0.value.resolvedAt > $1.value.resolvedAt }
                    .prefix(Self.resolutionCacheCapacity)
                resolutionCache = Dictionary(
                    uniqueKeysWithValues: newest.map { ($0.key, $0.value) }
                )
            }
            stateLock.unlock()
        }

        var merged: [String] = []
        var seenMerged = Set<String>()

        func appendUnique(_ address: String) {
            guard seenMerged.count < Self.maxResolvedAddresses,
                  seenMerged.insert(address).inserted else {
                return
            }
            merged.append(address)
        }

        for address in literalAddresses {
            appendUnique(address)
        }
        for hostname in hostnames {
            for address in hostResults[hostname] ?? [] {
                appendUnique(address)
            }
        }
        return merged
    }

    private static func resolveHostnames(
        _ hostnames: [String]
    ) -> [String: [String]] {
        guard !hostnames.isEmpty else { return [:] }

        let store = ResolutionStore()
        let workQueue = ResolutionWorkQueue(hosts: hostnames)
        let group = DispatchGroup()
        let queue = DispatchQueue(
            label: "com.nativevpn.daemon.killswitch-dns",
            attributes: .concurrent
        )
        let workerCount = min(hostnames.count, resolutionWorkerCount)

        for _ in 0..<workerCount {
            group.enter()
            queue.async {
                while let hostname = workQueue.next() {
                    store.set(resolveHost(hostname), for: hostname)
                }
                group.leave()
            }
        }

        _ = group.wait(timeout: .now() + resolutionTimeout)
        return store.snapshot()
    }

    private static func resolveHost(_ hostname: String) -> [String] {
        var hints = addrinfo()
        hints.ai_flags = 0
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var infoPointer: UnsafeMutablePointer<addrinfo>?
        let status = hostname.withCString { hostPointer in
            getaddrinfo(hostPointer, nil, &hints, &infoPointer)
        }
        guard status == 0, let first = infoPointer else {
            return []
        }
        defer { freeaddrinfo(first) }

        var addresses: [String] = []
        var seen = Set<String>()
        var cursor: UnsafeMutablePointer<addrinfo>? = first

        while let info = cursor {
            let entry = info.pointee
            if entry.ai_family == AF_INET, let rawAddress = entry.ai_addr {
                let socketAddress = rawAddress.withMemoryRebound(
                    to: sockaddr_in.self,
                    capacity: 1
                ) { pointer in
                    pointer.pointee
                }
                var address = socketAddress.sin_addr
                if let text = formatIPv4(&address),
                   seen.insert(text).inserted {
                    addresses.append(text)
                }
            } else if entry.ai_family == AF_INET6,
                      let rawAddress = entry.ai_addr {
                let socketAddress = rawAddress.withMemoryRebound(
                    to: sockaddr_in6.self,
                    capacity: 1
                ) { pointer in
                    pointer.pointee
                }
                var address = socketAddress.sin6_addr
                if let text = formatIPv6(&address),
                   seen.insert(text).inserted {
                    addresses.append(text)
                }
            }
            cursor = entry.ai_next
        }
        return addresses
    }

    private static func normalizedHostInput(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("["),
           value.hasSuffix("]"),
           value.count > 2 {
            value.removeFirst()
            value.removeLast()
        }
        return value
    }

    private static func normalizedHostname(_ raw: String) -> String? {
        var value = normalizedHostInput(raw).lowercased()
        if value.hasSuffix(".") {
            value.removeLast()
        }
        guard !value.isEmpty, value.count <= 253 else {
            return nil
        }

        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return nil }

        for label in labels {
            guard !label.isEmpty,
                  label.count <= 63,
                  label.first != "-",
                  label.last != "-" else {
                return nil
            }
            for scalar in label.unicodeScalars {
                let code = scalar.value
                let isDigit = code >= 48 && code <= 57
                let isLowercaseASCII = code >= 97 && code <= 122
                guard isDigit || isLowercaseASCII || code == 45 else {
                    return nil
                }
            }
        }

        if labels.count == 4,
           labels.allSatisfy({ label in
               label.unicodeScalars.allSatisfy { scalar in
                   scalar.value >= 48 && scalar.value <= 57
               }
           }) {
            return nil
        }

        return value
    }

    private static func canonicalIPAddress(_ raw: String) -> String? {
        let value = normalizedHostInput(raw)
        guard !value.isEmpty, value.count <= 64 else {
            return nil
        }

        var ipv4 = in_addr()
        let isIPv4 = value.withCString { pointer in
            inet_pton(AF_INET, pointer, &ipv4)
        }
        if isIPv4 == 1, let formatted = formatIPv4(&ipv4) {
            return formatted
        }

        var ipv6 = in6_addr()
        let isIPv6 = value.withCString { pointer in
            inet_pton(AF_INET6, pointer, &ipv6)
        }
        if isIPv6 == 1, let formatted = formatIPv6(&ipv6) {
            return formatted
        }
        return nil
    }

    private static func formatIPv4(_ address: inout in_addr) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        let result = withUnsafePointer(to: &address) { pointer in
            inet_ntop(AF_INET, pointer, &buffer, socklen_t(buffer.count))
        }
        guard result != nil else { return nil }
        return buffer.withUnsafeBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else { return "" }
            return String(cString: baseAddress)
        }
    }

    private static func formatIPv6(_ address: inout in6_addr) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let result = withUnsafePointer(to: &address) { pointer in
            inet_ntop(AF_INET6, pointer, &buffer, socklen_t(buffer.count))
        }
        guard result != nil else { return nil }
        return buffer.withUnsafeBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else { return "" }
            return String(cString: baseAddress)
        }
    }

    private static func isValidTunInterface(_ raw: String) -> Bool {
        validatedTunInterface(raw) != nil
    }

    private static func validatedTunInterface(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("utun"),
              value.count > 4,
              value.count <= 10 else {
            return nil
        }
        let digits = value.dropFirst(4)
        guard digits.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
            return nil
        }
        return value
    }

    // MARK: - pfctl Helpers

    private func runPFCTL(
        _ arguments: [String],
        stdinData: Data? = nil
    ) -> CommandResult {
        if let stdinData {
            return CommandRunner.run(
                executable: Self.pfctlExecutable,
                arguments: arguments,
                stdinData: stdinData,
                timeout: Self.pfctlTimeout
            )
        }
        return CommandRunner.run(
            executable: Self.pfctlExecutable,
            arguments: arguments,
            timeout: Self.pfctlTimeout
        )
    }

    private static func parseEnableToken(from output: String) -> UInt64? {
        for line in output.split(whereSeparator: \.isNewline) {
            let lowercased = line.lowercased()
            guard let tokenRange = lowercased.range(of: "token") else {
                continue
            }
            let suffix = lowercased[tokenRange.upperBound...]
            let digits = suffix
                .drop(while: { !$0.isNumber })
                .prefix(while: { $0.isNumber })
            if let value = UInt64(String(digits)) {
                return value
            }
        }
        return nil
    }

    private static func indicatesPFNotEnabled(_ result: CommandResult) -> Bool {
        let output = result.output.lowercased()
        return output.contains("pf not enabled")
            || output.contains("pf disabled")
    }

    private static func diagnostic(_ result: CommandResult) -> String {
        let output = result.output.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !output.isEmpty else {
            return result.diagnosticDescription
        }
        return "\(result.diagnosticDescription): \(String(output.suffix(500)))"
    }
}
