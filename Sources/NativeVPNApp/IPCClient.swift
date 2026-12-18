import Darwin
import Foundation
import SharedIPC
import VPNCore

enum IPCClientError: Error, LocalizedError, Sendable {
    case invalidSocketPath
    case daemonUnavailable(String)
    case timeout(TimeInterval)
    case posix(operation: String, code: Int32)
    case transport(String)
    case decodingFailed(String)
    case unexpectedResponse

    var errorDescription: String? {
        message(language: .auto)
    }

    func message(language: AppLanguage) -> String {
        switch self {
        case .invalidSocketPath:
            return L10n.t("ipc.invalid_socket_path", language)
        case .daemonUnavailable:
            return L10n.t("ipc.daemon_unavailable", language)
        case .timeout(let seconds):
            return L10n.format(
                "ipc.timeout",
                language,
                String(Int(seconds))
            )
        case .posix(let operation, let code):
            return L10n.format(
                "ipc.posix",
                language,
                operation,
                String(code),
                String(cString: strerror(code))
            )
        case .transport(let message):
            return L10n.format("ipc.transport", language, message)
        case .decodingFailed(let message):
            return L10n.format("ipc.decoding", language, message)
        case .unexpectedResponse:
            return L10n.t("ipc.unexpected", language)
        }
    }
}

/// Lightweight blocking-POSIX Unix domain socket client executed off the main actor.
struct IPCClient: Sendable {
    let timeout: TimeInterval

    init(timeout: TimeInterval = 5) {
        self.timeout = timeout
    }

    func send(_ request: DaemonRequest) async throws -> DaemonResponse {
        let timeout = self.timeout
        return try await Task.detached(priority: .utility) {
            try Self.sendBlocking(request, timeout: timeout)
        }.value
    }

    func resetKillSwitch() async throws -> DaemonResponse {
        try await send(.resetKillSwitch)
    }

    private static func sendBlocking(
        _ request: DaemonRequest,
        timeout: TimeInterval
    ) throws -> DaemonResponse {
        let path = IPCConstants.socketPath
        var address = sockaddr_un()
        let maxPathLength = MemoryLayout.size(ofValue: address.sun_path)
        let pathBytes = Array(path.utf8CString)
        guard pathBytes.count <= maxPathLength else {
            throw IPCClientError.invalidSocketPath
        }

        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            guard let destinationBase = destination.baseAddress else { return }
            pathBytes.withUnsafeBytes { source in
                guard let sourceBase = source.baseAddress else { return }
                _ = memcpy(destinationBase, sourceBase, pathBytes.count)
            }
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw IPCClientError.posix(operation: "socket", code: errno)
        }
        defer { _ = Darwin.close(fd) }

        var noSigPipe: Int32 = 1
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &noSigPipe,
            socklen_t(MemoryLayout<Int32>.size)
        )

        let clampedTimeout = max(0.1, timeout)
        let seconds = Int(clampedTimeout)
        let microseconds = Int32((clampedTimeout - Double(seconds)) * 1_000_000)
        var socketTimeout = timeval(tv_sec: seconds, tv_usec: microseconds)
        let timeoutSize = socklen_t(MemoryLayout<timeval>.size)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &socketTimeout, timeoutSize)
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &socketTimeout, timeoutSize)

        let connectResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(
                    fd,
                    sockaddrPointer,
                    socklen_t(MemoryLayout<sockaddr_un>.size)
                )
            }
        }
        if connectResult != 0 {
            let code = errno
            if code == ENOENT || code == ECONNREFUSED || code == ENXIO {
                throw IPCClientError.daemonUnavailable(path)
            }
            throw IPCClientError.posix(operation: "connect", code: code)
        }

        do {
            let frame = try IPCFraming.encode(request)
            try IPCFraming.writeAll(fd: fd, data: frame)
            let responseData = try IPCFraming.readFrame(from: fd)
            do {
                return try JSONDecoder().decode(DaemonResponse.self, from: responseData)
            } catch {
                throw IPCClientError.decodingFailed(error.localizedDescription)
            }
        } catch let error as IPCFramingError {
            if case .posixError(let code) = error, code == EAGAIN || code == EWOULDBLOCK {
                throw IPCClientError.timeout(clampedTimeout)
            }
            throw IPCClientError.transport(error.localizedDescription)
        }
    }
}

enum MemoryMetrics {
    static func currentProcessPhysFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(
                    mach_task_self_,
                    task_flavor_t(TASK_VM_INFO),
                    rebound,
                    &count
                )
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func physFootprint(pid: Int32) -> UInt64 {
        guard pid > 0 else { return 0 }
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(
                to: Optional<UnsafeMutableRawPointer>.self,
                capacity: 1
            ) { rawPointer in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rawPointer)
            }
        }
        return result == 0 ? info.ri_phys_footprint : 0
    }
}

enum LocalRunnerError: Error, LocalizedError, Sendable {
    case binaryNotFound
    case launchFailed(String)

    var errorDescription: String? {
        message(language: .auto)
    }

    func message(language: AppLanguage) -> String {
        switch self {
        case .binaryNotFound:
            return L10n.t("local.binary_not_found", language)
        case .launchFailed(let message):
            return L10n.format("local.launch_failed", language, message)
        }
    }
}

private final class StderrRingBuffer: @unchecked Sendable {
    private let queue = DispatchQueue(
        label: "com.nativevpn.local-runner.stderr"
    )
    private let capacity: Int
    private var partialLine = ""
    private var activeGeneration: UUID?
    private var storage: [String?]
    private var nextWriteIndex = 0
    private var storedCount = 0

    init(capacity: Int = 500) {
        self.capacity = max(1, capacity)
        self.storage = Array(repeating: nil, count: self.capacity)
    }

    func reset(generation: UUID) {
        queue.sync {
            activeGeneration = generation
            partialLine = ""
            storage = Array(repeating: nil, count: capacity)
            nextWriteIndex = 0
            storedCount = 0
        }
    }

    func append(_ data: Data, generation: UUID) {
        queue.async { [weak self] in
            guard let self, activeGeneration == generation else {
                return
            }
            let text = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "\r", with: "")
            partialLine.append(text)

            while let newlineIndex = partialLine.firstIndex(of: "\n") {
                let line = String(partialLine[..<newlineIndex])
                partialLine = String(
                    partialLine[partialLine.index(after: newlineIndex)...]
                )
                appendLine(line)
            }
            if partialLine.count > 8192 {
                appendLine(String(partialLine.prefix(8192)))
                partialLine = ""
            }
        }
    }

    func finish(generation: UUID) {
        queue.async { [weak self] in
            self?.finishLocked(generation: generation)
        }
    }

    func finishAndWait(generation: UUID) {
        queue.sync {
            finishLocked(generation: generation)
        }
    }

    func clear() {
        queue.sync {
            activeGeneration = nil
            partialLine = ""
            storage = Array(repeating: nil, count: capacity)
            nextWriteIndex = 0
            storedCount = 0
        }
    }

    func lines(limit: Int) -> [String] {
        queue.sync {
            let count = min(max(limit, 0), storedCount)
            guard count > 0 else {
                return []
            }
            let start = (nextWriteIndex - count + capacity) % capacity
            var result: [String] = []
            result.reserveCapacity(count)
            for offset in 0..<count {
                if let line = storage[(start + offset) % capacity] {
                    result.append(line)
                }
            }
            return result
        }
    }

    private func finishLocked(generation: UUID) {
        guard activeGeneration == generation else {
            return
        }
        flushPartialLineLocked()
        activeGeneration = nil
    }

    private func flushPartialLineLocked() {
        guard !partialLine.isEmpty else {
            return
        }
        appendLine(partialLine)
        partialLine = ""
    }

    private func appendLine(_ rawLine: String) {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }
        let limited = trimmed.count > 2048
            ? String(trimmed.prefix(2048))
            : trimmed
        storage[nextWriteIndex] = limited
        nextWriteIndex = (nextWriteIndex + 1) % capacity
        if storedCount < capacity {
            storedCount += 1
        }
    }
}

/// Runs sing-box without root for `TunnelMode.systemProxy`.
@MainActor
final class LocalSystemProxyRunner {
    private static let cacheResetThresholdBytes: UInt64 = 16 * 1024 * 1024

    struct Status: Equatable, Sendable {
        var isRunning: Bool = false
        var pid: Int32? = nil
        var physFootprintBytes: UInt64 = 0
        var lastError: String? = nil
        var binaryPath: String? = nil
        var mixedProxyPort: Int? = nil
        var systemProxyEnabled: Bool = false
        var systemProxyMessage: String? = nil
    }

    nonisolated static var applicationSupportDirectory: URL {
        ConfigStore.defaultFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("local-run", isDirectory: true)
    }

    nonisolated static var configFileURL: URL {
        applicationSupportDirectory.appendingPathComponent("config.json")
    }

    nonisolated static var cacheFilePath: String {
        applicationSupportDirectory.appendingPathComponent("cache.db").path
    }

    nonisolated static var rulesetsDirectory: String {
        applicationSupportDirectory.appendingPathComponent("rulesets", isDirectory: true).path
    }

    private(set) var lastError: String?
    private(set) var systemProxyMessage: String?

    private var process: Process?
    private var stderrPipe: Pipe?
    private let stderrCapture = StderrRingBuffer(capacity: 500)
    private var generation = UUID()
    private var currentMixedProxyPort: Int?
    private var configuredProxyServices: [String] = []
    private var interfaceLanguage: AppLanguage = .auto

    var hasConfiguredSystemProxy: Bool {
        !configuredProxyServices.isEmpty
    }

    var currentPID: Int32? {
        process?.isRunning == true ? process?.processIdentifier : nil
    }

    nonisolated static func generateClashAPISecret() -> String {
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 32)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: UInt8.min...UInt8.max, using: &generator)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func findSingBoxBinary() -> URL? {
        var candidates: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("sing-box"))
        }
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("build")
                .appendingPathComponent("sing-box")
        )
        candidates.append(
            URL(fileURLWithPath: IPCConstants.daemonBinDir)
                .appendingPathComponent("sing-box")
        )
        return candidates.first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }

    func start(
        configJSON: Data,
        memoryLimitMB: Int,
        gogc: Int,
        mixedProxyPort: Int,
        applySystemProxy: Bool = false,
        language: AppLanguage = .auto
    ) async throws -> Status {
        await stopProcessOnly()
        interfaceLanguage = language
        guard let binaryURL = Self.findSingBoxBinary() else {
            lastError = LocalRunnerError.binaryNotFound.message(language: language)
            throw LocalRunnerError.binaryNotFound
        }
        Self.removeOversizedCacheIfNeeded()

        let fileManager = FileManager.default
        let supportDirectory = Self.applicationSupportDirectory
        do {
            try fileManager.createDirectory(
                at: supportDirectory,
                withIntermediateDirectories: true
            )
            try? fileManager.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: supportDirectory.path
            )
            try fileManager.createDirectory(
                at: URL(fileURLWithPath: Self.rulesetsDirectory, isDirectory: true),
                withIntermediateDirectories: true
            )
            try configJSON.write(to: Self.configFileURL, options: [.atomic])
            try? fileManager.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: Self.configFileURL.path
            )
        } catch {
            let runnerError = LocalRunnerError.launchFailed(error.localizedDescription)
            lastError = runnerError.message(language: language)
            throw runnerError
        }

        let process = Process()
        process.executableURL = binaryURL
        process.arguments = [
            "run",
            "-c",
            Self.configFileURL.path,
            "--disable-color",
        ]
        process.currentDirectoryURL = supportDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice

        let clampedMemoryLimitMB = CoreMemoryPolicy.clampedMemoryLimitMB(
            memoryLimitMB
        )
        let clampedGOGC = CoreMemoryPolicy.clampedGOGC(gogc)
        var environment = ProcessInfo.processInfo.environment
        environment["GOMEMLIMIT"] = "\(CoreMemoryPolicy.softGoMemoryLimitMiB(for: clampedMemoryLimitMB))MiB"
        environment["GOGC"] = "\(clampedGOGC)"
        process.environment = environment

        let pipe = Pipe()
        process.standardError = pipe

        let runGeneration = UUID()
        generation = runGeneration
        lastError = nil
        systemProxyMessage = nil
        stderrCapture.reset(generation: runGeneration)
        currentMixedProxyPort = mixedProxyPort

        process.terminationHandler = { [weak self] terminatedProcess in
            let code = terminatedProcess.terminationStatus
            Task { @MainActor [weak self] in
                self?.handleTermination(generation: runGeneration, code: code)
            }
        }

        do {
            try process.run()
        } catch {
            self.process = nil
            self.stderrPipe = nil
            lastError = error.localizedDescription
            throw LocalRunnerError.launchFailed(error.localizedDescription)
        }

        self.process = process
        self.stderrPipe = pipe

        let readHandle = pipe.fileHandleForReading
        let capture = stderrCapture
        readHandle.readabilityHandler = { [capture, runGeneration] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                capture.finish(generation: runGeneration)
                return
            }
            capture.append(data, generation: runGeneration)
        }

        // Verify sing-box did not immediately crash on startup (e.g. bad config/port conflict).
        try? await Task.sleep(nanoseconds: 250_000_000)
        if !process.isRunning {
            let tail = stderrCapture.lines(limit: 6).joined(separator: "\n")
            let detail = tail.isEmpty
                ? L10n.format(
                    "local.exit_code",
                    language,
                    String(process.terminationStatus)
                )
                : tail
            await stopProcessOnly()
            lastError = detail
            throw LocalRunnerError.launchFailed(detail)
        }

        if applySystemProxy {
            let result = await SystemProxyConfigurator.enable(
                host: "127.0.0.1",
                port: mixedProxyPort,
                language: language
            )
            configuredProxyServices = result.services
            systemProxyMessage = result.message
        }

        return status()
    }

    private static func removeOversizedCacheIfNeeded() {
        let path = cacheFilePath
        guard let attributes = try? FileManager.default.attributesOfItem(
            atPath: path
        ),
        let fileSize = attributes[.size] as? NSNumber,
        fileSize.uint64Value > cacheResetThresholdBytes else {
            return
        }
        try? FileManager.default.removeItem(atPath: path)
    }

    func reload(
        configJSON: Data,
        memoryLimitMB: Int,
        gogc: Int,
        mixedProxyPort: Int,
        language: AppLanguage = .auto
    ) async throws -> Status {
        await stopProcessOnly()
        return try await start(
            configJSON: configJSON,
            memoryLimitMB: memoryLimitMB,
            gogc: gogc,
            mixedProxyPort: mixedProxyPort,
            applySystemProxy: false,
            language: language
        )
    }

    func stop(
        resetSystemProxy: Bool = true,
        language: AppLanguage = .auto
    ) async {
        await stopProcessOnly()
        interfaceLanguage = language
        stderrCapture.clear()
        currentMixedProxyPort = nil
        if resetSystemProxy, !configuredProxyServices.isEmpty {
            let message = await SystemProxyConfigurator.disable(
                services: configuredProxyServices,
                language: language
            )
            configuredProxyServices.removeAll()
            systemProxyMessage = message
        } else {
            systemProxyMessage = nil
        }
    }

    func applySystemProxy(
        enabled: Bool,
        port: Int,
        language: AppLanguage = .auto
    ) async -> String? {
        interfaceLanguage = language
        if enabled {
            let result = await SystemProxyConfigurator.enable(
                host: "127.0.0.1",
                port: port,
                language: language
            )
            configuredProxyServices = result.services
            systemProxyMessage = result.message
            return result.message
        }

        let services = configuredProxyServices
        let message = await SystemProxyConfigurator.disable(
            services: services,
            language: language
        )
        configuredProxyServices.removeAll()
        systemProxyMessage = message
        return message
    }

    func status() -> Status {
        let running = process?.isRunning == true
        let pid = running ? process?.processIdentifier : nil
        return Status(
            isRunning: running,
            pid: pid,
            physFootprintBytes: pid.map { MemoryMetrics.physFootprint(pid: $0) } ?? 0,
            lastError: lastError,
            binaryPath: Self.findSingBoxBinary()?.path,
            mixedProxyPort: currentMixedProxyPort,
            systemProxyEnabled: !configuredProxyServices.isEmpty,
            systemProxyMessage: systemProxyMessage
        )
    }

    func recentLogs(limit: Int = 500) -> [String] {
        let cappedLimit = max(1, min(limit, 500))
        return stderrCapture.lines(limit: cappedLimit)
    }

    private func stopProcessOnly() async {
        let stoppedGeneration = generation
        generation = UUID()
        stderrCapture.finishAndWait(generation: stoppedGeneration)
        let activeProcess = process
        let activePipe = stderrPipe
        process = nil
        stderrPipe = nil
        activePipe?.fileHandleForReading.readabilityHandler = nil

        if let activeProcess, activeProcess.isRunning {
            _ = kill(activeProcess.processIdentifier, SIGTERM)
            for _ in 0..<40 {
                if !activeProcess.isRunning { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if activeProcess.isRunning {
                _ = kill(activeProcess.processIdentifier, SIGKILL)
            }
        }
        if let activePipe {
            try? activePipe.fileHandleForReading.close()
        }
    }

    private func handleTermination(generation terminatedGeneration: UUID, code: Int32) {
        guard terminatedGeneration == generation else { return }
        stderrCapture.finishAndWait(generation: terminatedGeneration)
        process = nil
        stderrPipe = nil
        currentMixedProxyPort = nil
        if lastError == nil {
            let lines = stderrCapture.lines(limit: 500)
            let diagnostic = lines.last(where: { line in
                let upper = line.uppercased()
                return upper.contains("FATAL") || upper.contains("ERROR")
            }) ?? lines.last
            if let diagnostic {
                lastError = "sing-box: \(diagnostic)"
            } else {
                lastError = L10n.format(
                    "local.exited_code",
                    interfaceLanguage,
                    String(code)
                )
            }
        }
    }
}

private enum SystemProxyConfigurator {
    struct CommandResult: Sendable {
        let status: Int32
        let output: String
    }

    static func enable(
        host: String,
        port: Int,
        language: AppLanguage
    ) async -> (services: [String], message: String?) {
        let listed = await run(
            executable: "/usr/sbin/networksetup",
            arguments: ["-listallnetworkservices"]
        )
        guard !failed(listed) else {
            return (
                [],
                L10n.format("proxy.list_failed", language, listed.output)
            )
        }

        let services = listed.output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("*")
                    && !line.lowercased().contains("denotes")
            }

        guard !services.isEmpty else {
            return ([], L10n.t("proxy.no_services", language))
        }

        var configured: [String] = []
        var firstError: String?

        for service in services {
            let commands: [[String]] = [
                ["-setwebproxy", service, host, String(port)],
                ["-setsecurewebproxy", service, host, String(port)],
                ["-setsocksfirewallproxy", service, host, String(port)],
                ["-setwebproxystate", service, "on"],
                ["-setsecurewebproxystate", service, "on"],
                ["-setsocksfirewallproxystate", service, "on"],
            ]

            var serviceSucceeded = true
            for arguments in commands {
                let result = await run(
                    executable: "/usr/sbin/networksetup",
                    arguments: arguments
                )
                if failed(result) {
                    serviceSucceeded = false
                    if firstError == nil {
                        firstError = result.output
                    }
                    break
                }
            }
            if serviceSucceeded {
                configured.append(service)
            }
        }

        if configured.isEmpty {
            let reason = firstError?.isEmpty == false
                ? firstError!
                : L10n.t("proxy.admin_required", language)
            return (
                [],
                L10n.format(
                    "proxy.enable_failed",
                    language,
                    reason,
                    host,
                    String(port)
                )
            )
        }

        if let firstError, !firstError.isEmpty {
            return (
                configured,
                L10n.format("proxy.partial", language, firstError)
            )
        }
        return (configured, nil)
    }

    static func disable(
        services: [String],
        language: AppLanguage
    ) async -> String? {
        guard !services.isEmpty else { return nil }
        var firstError: String?

        for service in services {
            let commands: [[String]] = [
                ["-setwebproxystate", service, "off"],
                ["-setsecurewebproxystate", service, "off"],
                ["-setsocksfirewallproxystate", service, "off"],
            ]
            for arguments in commands {
                let result = await run(
                    executable: "/usr/sbin/networksetup",
                    arguments: arguments
                )
                if failed(result), firstError == nil {
                    firstError = result.output
                }
            }
        }
        return firstError?.isEmpty == false
            ? L10n.format("proxy.reset_failed", language, firstError!)
            : nil
    }

    private static func failed(_ result: CommandResult) -> Bool {
        if result.status != 0 { return true }
        let lower = result.output.lowercased()
        return lower.contains("** error")
            || lower.contains("must be root")
            || lower.contains("not authorized")
    }

    private static func run(
        executable: String,
        arguments: [String]
    ) async -> CommandResult {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            do {
                try process.run()
                let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let output = String(decoding: outputData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let errorOutput = String(decoding: errorData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let combined = [errorOutput, output]
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                return CommandResult(status: process.terminationStatus, output: combined)
            } catch {
                return CommandResult(status: -1, output: error.localizedDescription)
            }
        }.value
    }
}
