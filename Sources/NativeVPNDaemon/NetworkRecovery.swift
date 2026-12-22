import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import Network

struct SessionStateMarker: Codable, Sendable, Equatable {
    let systemProxyEnabled: Bool
    let networkServices: [String]
    let tunMode: Bool
    let originalDNSByService: [String: [String]]?
    let tunDNSConfigured: Bool?
}

enum NetworkRecoveryError: Error, LocalizedError, Sendable {
    case invalidProxyPort(Int?)
    case proxyConfigurationFailed(String)
    case markerWriteFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidProxyPort(let port):
            if let port {
                return "System proxy port is outside 1...65535: \(port)"
            }
            return "System proxy port is missing"
        case .proxyConfigurationFailed(let detail):
            return "Failed to configure macOS system proxy: \(detail)"
        case .markerWriteFailed(let detail):
            return "Failed to persist network recovery marker: \(detail)"
        }
    }

    var errorCode: String {
        switch self {
        case .invalidProxyPort:
            return "invalid_configuration"
        case .proxyConfigurationFailed, .markerWriteFailed:
            return "network_configuration_failed"
        }
    }
}

/// Owns macOS network side effects and crash-safe recovery for one daemon session.
final class NetworkRecovery: @unchecked Sendable {
    private static let networksetupPath = "/usr/sbin/networksetup"
    private static let scutilPath = "/usr/sbin/scutil"
    private static let ipconfigPath = "/usr/sbin/ipconfig"
    private static let dscacheutilPath = "/usr/bin/dscacheutil"
    private static let killallPath = "/usr/bin/killall"

    static let tunDNSIPv4 = "172.19.0.2"
    private static let stuckTUNIPv4 = "172.19.0.1"
    private static let stuckTUNIPv6 = "fdfe:dcba:9876::1"

    // iokit_common_msg(x) == (sys_iokit | sub_iokit_common | x) == 0xE0000000 | x
    private static let powerCanSystemSleep: UInt32 = 0xE0000270
    private static let powerWillSleep: UInt32 = 0xE0000280
    private static let powerHasPoweredOn: UInt32 = 0xE0000300

    private let runDir: String
    private let markerPath: String

    private let sessionLock = NSLock()
    private var currentMarker: SessionStateMarker?

    private let callbacksLock = NSLock()
    private var logHandler: (@Sendable (String) -> Void)?
    private var networkOrWakeHandler: (@Sendable () -> Void)?

    private let monitoringLock = NSLock()
    private let networkQueue = DispatchQueue(
        label: "com.nativevpn.daemon.network-recovery"
    )
    private var pathMonitor: NWPathMonitor?
    private var monitoringStarted = false
    private var activeInterfaceName: String?
    private var lastPathSatisfied: Bool?
    private var processedInitialPath = false
    private var powerConnection: io_connect_t = 0
    private var notificationPort: IONotificationPortRef?
    private var powerNotifier: io_object_t = 0

    init(runDir: String) {
        self.runDir = URL(fileURLWithPath: runDir).standardizedFileURL.path
        self.markerPath = self.runDir + "/session.active"
    }

    deinit {
        stopMonitoring()
    }

    var activeInterface: String? {
        monitoringLock.lock()
        defer { monitoringLock.unlock() }
        return activeInterfaceName
    }

    func setCallbacks(
        log: @escaping @Sendable (String) -> Void,
        onNetworkOrWakeChanged: @escaping @Sendable () -> Void
    ) {
        callbacksLock.lock()
        logHandler = log
        networkOrWakeHandler = onNetworkOrWakeChanged
        callbacksLock.unlock()
    }

    // MARK: - Startup Recovery

    /// Checks for a leftover active-session marker and restores host networking
    /// if the previous daemon did not exit cleanly. Always flushes DNS caches.
    @discardableResult
    func recoverIfNeeded() -> Bool {
        sessionLock.lock()
        defer { sessionLock.unlock() }

        let markerExists = SecureFileIO.fileExists(markerPath)
        if markerExists {
            var marker: SessionStateMarker?
            do {
                let data = try SecureFileIO.readRegularFile(
                    path: markerPath,
                    maxBytes: 64 * 1024
                )
                marker = try JSONDecoder().decode(SessionStateMarker.self, from: data)
            } catch {
                log("recovery marker is invalid; performing conservative cleanup: \(error.localizedDescription)")
            }

            let savedServices = marker?.networkServices ?? []
            let services = uniqueServices(
                savedServices + enumerateEnabledNetworkServices()
            )

            log("recovering stale network session state")
            disableSystemProxies(for: services)
            restoreDNS(from: marker, services: services)
        }

        flushDNSCache()
        if markerExists {
            try? SecureFileIO.removeIfExists(markerPath)
            currentMarker = nil
            log("stale network session recovery complete")
        }
        return markerExists
    }

    // MARK: - Session Lifecycle

    func activateSession(
        systemProxyEnabled: Bool,
        tunMode: Bool,
        proxyPort: Int?
    ) throws {
        sessionLock.lock()
        defer { sessionLock.unlock() }

        if systemProxyEnabled {
            guard let proxyPort, (1...65535).contains(proxyPort) else {
                throw NetworkRecoveryError.invalidProxyPort(proxyPort)
            }
        }

        let services = (systemProxyEnabled || tunMode)
            ? enumerateEnabledNetworkServices()
            : []

        var originalDNSByService: [String: [String]]?
        if tunMode {
            let previousMarker = currentMarker
                ?? (SecureFileIO.fileExists(markerPath) ? readMarkerUnlocked() : nil)
            let previousBackup = previousMarker?.tunDNSConfigured == true
                ? (previousMarker?.originalDNSByService ?? [:])
                : [:]
            var backup: [String: [String]] = [:]
            for service in services {
                let current = runNetworkSetup(["-getdnsservers", service])
                guard current.succeeded else {
                    if let existing = previousBackup[service] {
                        backup[service] = existing
                    } else {
                        log(
                            "warning: unable to read current DNS for '\(service)': \(compactDiagnostic(current))"
                        )
                    }
                    continue
                }
                if containsTUNDNS(current.output, address: Self.tunDNSIPv4),
                   let existing = previousBackup[service] {
                    backup[service] = existing
                    continue
                }
                if current.output.lowercased().contains("aren't any dns servers") {
                    backup[service] = []
                } else {
                    let nonTUNLines = current.output
                        .split(whereSeparator: \.isNewline)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty && !containsStuckTUNDNS($0) }
                    backup[service] = nonTUNLines
                }
            }
            originalDNSByService = backup
        }

        let marker = SessionStateMarker(
            systemProxyEnabled: systemProxyEnabled,
            networkServices: services,
            tunMode: tunMode,
            originalDNSByService: originalDNSByService,
            tunDNSConfigured: false
        )

        // Journal the session before mutating system networking state so a
        // SIGKILL/power loss at any later point remains recoverable.
        do {
            let data = try JSONEncoder().encode(marker)
            try SecureFileIO.writeAtomically(data, to: markerPath, mode: 0o600)
        } catch {
            throw NetworkRecoveryError.markerWriteFailed(error.localizedDescription)
        }
        currentMarker = marker

        if systemProxyEnabled, let proxyPort {
            var failures: [String] = []
            for service in services {
                let protocolCommands: [(set: String, state: String)] = [
                    ("setwebproxy", "setwebproxystate"),
                    ("setsecurewebproxy", "setsecurewebproxystate"),
                    ("setsocksfirewallproxy", "setsocksfirewallproxystate"),
                ]
                for command in protocolCommands {
                    let setResult = runNetworkSetup([
                        command.set,
                        service,
                        "127.0.0.1",
                        String(proxyPort),
                    ])
                    guard setResult.succeeded else {
                        failures.append(
                            "\(service) \(command.set): \(compactDiagnostic(setResult))"
                        )
                        continue
                    }

                    let stateResult = runNetworkSetup([
                        command.state,
                        service,
                        "on",
                    ])
                    if !stateResult.succeeded {
                        failures.append(
                            "\(service) \(command.state): \(compactDiagnostic(stateResult))"
                        )
                    }
                }
            }

            if !failures.isEmpty {
                disableSystemProxies(for: services)
                restoreDNS(from: marker, services: services)
                try? SecureFileIO.removeIfExists(markerPath)
                currentMarker = nil
                flushDNSCache()
                throw NetworkRecoveryError.proxyConfigurationFailed(
                    failures.joined(separator: "; ")
                )
            }

            log("enabled system proxy on \(services.count) network service(s) at 127.0.0.1:\(proxyPort)")
        }

        if tunMode {
            var tunDNSSuccessCount = 0
            for service in services {
                let result = runNetworkSetup([
                    "-setdnsservers",
                    service,
                    Self.tunDNSIPv4,
                ])
                if result.succeeded {
                    tunDNSSuccessCount += 1
                } else {
                    log(
                        "warning: failed to set TUN DNS for '\(service)': \(compactDiagnostic(result))"
                    )
                }
            }

            if tunDNSSuccessCount > 0 {
                let updatedMarker = SessionStateMarker(
                    systemProxyEnabled: systemProxyEnabled,
                    networkServices: services,
                    tunMode: tunMode,
                    originalDNSByService: originalDNSByService,
                    tunDNSConfigured: true
                )
                if let data = try? JSONEncoder().encode(updatedMarker) {
                    try? SecureFileIO.writeAtomically(data, to: markerPath, mode: 0o600)
                }
                currentMarker = updatedMarker
                flushDNSCache()
                log("enabled TUN DNS (\(Self.tunDNSIPv4)) on \(tunDNSSuccessCount) network service(s)")
            } else {
                log("warning: could not set TUN DNS (\(Self.tunDNSIPv4)) on any network service")
            }
        }
    }

    /// Cleanly disables daemon-managed system proxies, removes stale TUN DNS
    /// overrides only when present, removes the recovery marker, and flushes DNS.
    func cleanupAfterStop() {
        sessionLock.lock()
        defer { sessionLock.unlock() }

        var marker = currentMarker
        let markerExists = SecureFileIO.fileExists(markerPath)
        if marker == nil, markerExists {
            marker = readMarkerUnlocked()
        }

        if let marker {
            let needsServiceEnumeration =
                marker.systemProxyEnabled || marker.tunMode
            let services = uniqueServices(
                marker.networkServices
                    + (needsServiceEnumeration ? enumerateEnabledNetworkServices() : [])
            )

            if marker.systemProxyEnabled {
                disableSystemProxies(for: services)
            }
            if marker.tunMode || marker.originalDNSByService != nil {
                restoreDNS(from: marker, services: services)
            }
        } else if markerExists {
            // Corrupt marker: conservatively turn proxies off for active services.
            let services = enumerateEnabledNetworkServices()
            disableSystemProxies(for: services)
            clearStaleDNSOverrides(for: services)
        }

        flushDNSCache()
        try? SecureFileIO.removeIfExists(markerPath)
        currentMarker = nil
        log("network cleanup complete")
    }

    // MARK: - NWPathMonitor and System Wake

    func startMonitoring() {
        monitoringLock.lock()
        guard !monitoringStarted else {
            monitoringLock.unlock()
            return
        }
        monitoringStarted = true
        monitoringLock.unlock()

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            self?.handleNetworkPath(path)
        }
        monitoringLock.lock()
        pathMonitor = monitor
        monitoringLock.unlock()
        monitor.start(queue: networkQueue)

        var portRef: IONotificationPortRef?
        var notifier: io_object_t = 0
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let rootPort = IORegisterForSystemPower(
            refcon,
            &portRef,
            { refcon, _, messageType, messageArgument in
                guard let refcon else { return }
                let recovery = Unmanaged<NetworkRecovery>
                    .fromOpaque(refcon)
                    .takeUnretainedValue()
                recovery.handlePowerMessage(
                    messageType: messageType,
                    messageArgument: messageArgument
                )
            },
            &notifier
        )

        guard rootPort != 0, let portRef else {
            log("unable to register for macOS power notifications")
            return
        }

        monitoringLock.lock()
        powerConnection = rootPort
        notificationPort = portRef
        powerNotifier = notifier
        monitoringLock.unlock()
        IONotificationPortSetDispatchQueue(portRef, networkQueue)
    }

    func stopMonitoring() {
        monitoringLock.lock()
        guard monitoringStarted else {
            monitoringLock.unlock()
            return
        }
        monitoringStarted = false
        let monitor = pathMonitor
        pathMonitor = nil
        let connection = powerConnection
        powerConnection = 0
        let notifierPort = notificationPort
        notificationPort = nil
        var notifier = powerNotifier
        powerNotifier = 0
        monitoringLock.unlock()

        monitor?.pathUpdateHandler = nil
        monitor?.cancel()

        if notifier != 0 {
            _ = IODeregisterForSystemPower(&notifier)
        }
        if let notifierPort {
            IONotificationPortDestroy(notifierPort)
        }
        if connection != 0 {
            _ = IOServiceClose(connection)
        }
    }

    // MARK: - System Network Helpers

    private func handleNetworkPath(_ path: NWPath) {
        let satisfied = path.status == .satisfied
        let selectedInterface: String?
        if satisfied {
            let candidates = path.availableInterfaces.filter {
                $0.type != .loopback
            }
            let preferred = candidates.first {
                path.usesInterfaceType($0.type)
            } ?? candidates.first
            selectedInterface = preferred?.name
        } else {
            selectedInterface = nil
        }

        monitoringLock.lock()
        let previousInterface = activeInterfaceName
        let previousSatisfied = lastPathSatisfied
        let hadInitialPath = processedInitialPath
        activeInterfaceName = selectedInterface
        lastPathSatisfied = satisfied
        processedInitialPath = true
        monitoringLock.unlock()

        guard hadInitialPath else {
            return
        }
        let interfaceChanged = previousInterface != selectedInterface
        let satisfactionChanged = previousSatisfied != satisfied
        guard interfaceChanged || satisfactionChanged else {
            return
        }

        log(
            "network path changed (\(previousInterface ?? "none") -> \(selectedInterface ?? "none"))"
        )
        notifyNetworkOrWakeChanged()
    }

    private func handlePowerMessage(
        messageType: UInt32,
        messageArgument: UnsafeMutableRawPointer?
    ) {
        switch messageType {
        case Self.powerCanSystemSleep, Self.powerWillSleep:
            let notificationID = messageArgument.map { Int(bitPattern: $0) } ?? 0
            monitoringLock.lock()
            let connection = powerConnection
            monitoringLock.unlock()
            if connection != 0 {
                _ = IOAllowPowerChange(connection, notificationID)
            }

        case Self.powerHasPoweredOn:
            log("system wake detected")
            notifyNetworkOrWakeChanged()

        default:
            break
        }
    }

    private func notifyNetworkOrWakeChanged() {
        callbacksLock.lock()
        let handler = networkOrWakeHandler
        callbacksLock.unlock()
        handler?()
    }

    private func log(_ message: String) {
        callbacksLock.lock()
        let handler = logHandler
        callbacksLock.unlock()
        handler?(message)
    }

    private func enumerateEnabledNetworkServices() -> [String] {
        let result = runNetworkSetup(["-listallnetworkservices"])
        guard result.succeeded else {
            log("unable to list network services: \(compactDiagnostic(result))")
            return []
        }

        var services: [String] = []
        var seen = Set<String>()
        var isFirstLine = true
        for line in result.output.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let wasFirstLine = isFirstLine
            isFirstLine = false
            guard !trimmed.isEmpty else { continue }
            if wasFirstLine && trimmed.lowercased().contains("asterisk") {
                continue
            }
            if trimmed.lowercased().contains("denotes that a network service is disabled") {
                continue
            }
            if trimmed.hasPrefix("*") {
                continue
            }
            if seen.insert(trimmed).inserted {
                services.append(trimmed)
            }
        }
        return services
    }

    private func disableSystemProxies(for services: [String]) {
        guard !services.isEmpty else {
            return
        }
        var failureCount = 0
        for service in services {
            for stateCommand in [
                "setwebproxystate",
                "setsecurewebproxystate",
                "setsocksfirewallproxystate",
            ] {
                let result = runNetworkSetup([stateCommand, service, "off"])
                if !result.succeeded {
                    failureCount += 1
                    log(
                        "warning: \(stateCommand) failed for '\(service)': \(compactDiagnostic(result))"
                    )
                }
            }
        }
        if failureCount == 0 {
            log("disabled system proxies on \(services.count) network service(s)")
        }
    }

    func detectSystemUpstreamDNS() -> String? {
        sessionLock.lock()
        let marker = currentMarker
            ?? (SecureFileIO.fileExists(markerPath) ? readMarkerUnlocked() : nil)
        sessionLock.unlock()

        if let originalByService = marker?.originalDNSByService {
            let candidates = originalByService.keys.sorted().flatMap {
                originalByService[$0] ?? []
            }
            if let preferred = Self.selectPreferredUpstreamDNS(from: candidates) {
                return preferred
            }
        }

        var interfaces: [String] = []
        if let active = activeInterface, !active.isEmpty {
            interfaces.append(active)
        }
        if !interfaces.contains("en0") {
            interfaces.append("en0")
        }

        for iface in interfaces {
            let result = CommandRunner.run(
                executable: Self.ipconfigPath,
                arguments: ["getoption", iface, "domain_name_server"],
                timeout: 5
            )
            guard result.succeeded else {
                continue
            }
            let separators = CharacterSet.whitespacesAndNewlines
                .union(CharacterSet(charactersIn: ","))
            let candidates = result.output.components(separatedBy: separators)
            if let preferred = Self.selectPreferredUpstreamDNS(from: candidates) {
                return preferred
            }
        }

        let scutilResult = CommandRunner.run(
            executable: Self.scutilPath,
            arguments: ["--dns"],
            timeout: 5
        )
        if scutilResult.succeeded {
            var candidates: [String] = []
            for rawLine in scutilResult.output.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard line.hasPrefix("nameserver["),
                      let colonIndex = line.firstIndex(of: ":") else {
                    continue
                }
                let value = line[line.index(after: colonIndex)...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                candidates.append(value)
            }
            if let preferred = Self.selectPreferredUpstreamDNS(from: candidates) {
                return preferred
            }
        }

        return nil
    }

    private func restoreDNS(from marker: SessionStateMarker?, services: [String]) {
        var restoredServices = Set<String>()
        if let originalDNSByService = marker?.originalDNSByService {
            for service in originalDNSByService.keys.sorted() {
                let servers = originalDNSByService[service] ?? []
                let args: [String]
                if servers.isEmpty {
                    args = ["-setdnsservers", service, "Empty"]
                } else {
                    args = ["-setdnsservers", service] + servers
                }
                let result = runNetworkSetup(args)
                if result.succeeded {
                    restoredServices.insert(service)
                } else {
                    log(
                        "warning: failed to restore DNS for '\(service)': \(compactDiagnostic(result))"
                    )
                }
            }
            if !restoredServices.isEmpty {
                log("restored original DNS on \(restoredServices.count) network service(s)")
            }
        }

        let remainingServices = services.filter { !restoredServices.contains($0) }
        clearStaleDNSOverrides(for: remainingServices)
    }

    private func clearStaleDNSOverrides(for services: [String]) {
        guard !services.isEmpty else {
            return
        }
        let resolverSnapshot = CommandRunner.run(
            executable: Self.scutilPath,
            arguments: ["--dns"],
            timeout: 5
        )
        if resolverSnapshot.succeeded,
           containsStuckTUNDNS(resolverSnapshot.output) {
            log("detected stale TUN DNS addresses in resolver state")
        }

        for service in services {
            let current = runNetworkSetup(["-getdnsservers", service])
            guard current.succeeded,
                  containsStuckTUNDNS(current.output) else {
                continue
            }

            log("clearing stale TUN DNS override for '\(service)'")
            let reset = runNetworkSetup([
                "-setdnsservers",
                service,
                "Empty",
            ])
            if !reset.succeeded {
                log(
                    "warning: failed to clear DNS for '\(service)': \(compactDiagnostic(reset))"
                )
            }
        }
    }

    private func containsTUNDNS(_ text: String, address: String) -> Bool {
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",[]()\""))
        let needle = address.lowercased()
        for candidate in text.lowercased().components(separatedBy: separators) {
            if candidate == needle {
                return true
            }
        }
        return false
    }

    private func containsStuckTUNDNS(_ text: String) -> Bool {
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",[]()\""))
        for candidate in text.lowercased().components(separatedBy: separators) {
            if candidate == Self.stuckTUNIPv4
                || candidate == Self.tunDNSIPv4
                || candidate == Self.stuckTUNIPv6 {
                return true
            }
        }
        return false
    }

    private static func selectPreferredUpstreamDNS(from candidates: [String]) -> String? {
        var firstIPv6: String?
        for raw in candidates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()
            if isValidUpstreamIPv4(trimmed) {
                return trimmed
            }
            if firstIPv6 == nil, isValidUpstreamIPv6(lower) {
                firstIPv6 = trimmed
            }
        }
        return firstIPv6
    }

    private static func isValidUpstreamIPv4(_ candidate: String) -> Bool {
        if candidate == "0.0.0.0"
            || candidate.hasPrefix("127.")
            || candidate.hasPrefix("198.18.")
            || candidate.hasPrefix("198.19.")
            || candidate.hasPrefix("172.19.0.") {
            return false
        }
        var addr = in_addr()
        return candidate.withCString { inet_pton(AF_INET, $0, &addr) } == 1
    }

    private static func isValidUpstreamIPv6(_ lowerCandidate: String) -> Bool {
        if lowerCandidate == "::1"
            || lowerCandidate == "::"
            || lowerCandidate.hasPrefix("fdfe:dcba:9876::") {
            return false
        }
        var addr = in6_addr()
        return lowerCandidate.withCString { inet_pton(AF_INET6, $0, &addr) } == 1
    }

    private func flushDNSCache() {
        _ = CommandRunner.run(
            executable: Self.dscacheutilPath,
            arguments: ["-flushcache"],
            timeout: 5
        )
        _ = CommandRunner.run(
            executable: Self.killallPath,
            arguments: ["-HUP", "mDNSResponder"],
            timeout: 5
        )
    }

    private func runNetworkSetup(_ arguments: [String]) -> CommandResult {
        CommandRunner.run(
            executable: Self.networksetupPath,
            arguments: arguments,
            timeout: 8
        )
    }

    private func readMarkerUnlocked() -> SessionStateMarker? {
        do {
            let data = try SecureFileIO.readRegularFile(
                path: markerPath,
                maxBytes: 64 * 1024
            )
            return try JSONDecoder().decode(SessionStateMarker.self, from: data)
        } catch {
            log("recovery marker could not be read: \(error.localizedDescription)")
            return nil
        }
    }

    private func uniqueServices(_ services: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for service in services where !service.isEmpty {
            if seen.insert(service).inserted {
                result.append(service)
            }
        }
        return result
    }

    private func compactDiagnostic(_ result: CommandResult) -> String {
        let detail = result.output
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !detail.isEmpty else {
            return result.diagnosticDescription
        }
        let prefix = String(detail.prefix(240))
        return "\(result.diagnosticDescription): \(prefix)"
    }
}
