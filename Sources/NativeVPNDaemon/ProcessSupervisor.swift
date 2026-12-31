import Darwin
import Foundation
import Security
import SharedIPC
import VPNCore

enum ProcessSupervisorError: Error, LocalizedError, Sendable {
    case secretGenerationFailed(Int32)
    case invalidSystemProxyPort(Int)
    case configValidationFailed(String)
    case processSpawnFailed(code: Int32, message: String)
    case processStopTimedOut(pid: Int32)
    case ruleSetRejected(String)
    case ruleSetWriteFailed(String)
    case clashAPIError(String)
    case clashAPITimeout
    case sessionCancelled

    var errorDescription: String? {
        switch self {
        case .secretGenerationFailed(let code):
            return "SecRandomCopyBytes failed with status \(code)"
        case .invalidSystemProxyPort(let port):
            return "System proxy port is outside 1...65535: \(port)"
        case .configValidationFailed(let detail):
            return "sing-box configuration validation failed: \(detail)"
        case .processSpawnFailed(let code, let message):
            return "Failed to launch sing-box (\(code): \(message))"
        case .processStopTimedOut(let pid):
            return "sing-box pid \(pid) did not exit after SIGKILL"
        case .ruleSetRejected(let reason):
            return "Rule set rejected: \(reason)"
        case .ruleSetWriteFailed(let reason):
            return "Failed to install rule set: \(reason)"
        case .clashAPIError(let detail):
            return "Clash API request failed: \(detail)"
        case .clashAPITimeout:
            return "Clash API request timed out"
        case .sessionCancelled:
            return "Session start was cancelled"
        }
    }

    var errorCode: String {
        switch self {
        case .secretGenerationFailed:
            return "internal_error"
        case .invalidSystemProxyPort:
            return "invalid_configuration"
        case .configValidationFailed:
            return "config_validation_failed"
        case .processSpawnFailed, .processStopTimedOut:
            return "process_error"
        case .ruleSetRejected, .ruleSetWriteFailed:
            return "rule_set_rejected"
        case .clashAPIError, .clashAPITimeout:
            return "clash_api_error"
        case .sessionCancelled:
            return "session_cancelled"
        }
    }
}

private struct PreparedSession: Sendable {
    let clashAPIPort: Int
    let clashAPISecret: String
    let tunMode: Bool
    let enableSystemProxy: Bool
    let systemProxyPort: Int?
    let memoryLimitMB: Int
    let gogc: Int
}

private struct ChildExitInfo: Sendable {
    let exitCode: Int32?
    let terminationSignal: Int32?
    let waitError: Int32?

    var summary: String {
        if let waitError {
            return "waitpid failed (\(waitError): \(String(cString: strerror(waitError))))"
        }
        if let terminationSignal {
            return "terminated by signal \(terminationSignal)"
        }
        if let exitCode {
            return "exited with code \(exitCode)"
        }
        return "exited"
    }
}

private final class SpawnedChild: @unchecked Sendable {
    let id: UInt64
    let pid: Int32
    let logReadFD: Int32

    private let lock = NSLock()
    private var storedExitInfo: ChildExitInfo?
    private let exitSemaphore = DispatchSemaphore(value: 0)

    init(id: UInt64, pid: Int32, logReadFD: Int32) {
        self.id = id
        self.pid = pid
        self.logReadFD = logReadFD
    }

    var exitInfo: ChildExitInfo? {
        lock.lock()
        defer { lock.unlock() }
        return storedExitInfo
    }

    func markExited(_ info: ChildExitInfo) {
        lock.lock()
        let isFirst = storedExitInfo == nil
        if isFirst {
            storedExitInfo = info
        }
        lock.unlock()
        if isFirst {
            exitSemaphore.signal()
        }
    }

    func waitForExit(timeout: TimeInterval) -> Bool {
        if exitInfo != nil {
            return true
        }
        let result = exitSemaphore.wait(timeout: .now() + timeout)
        return result == .success || exitInfo != nil
    }
}

private final class ConnectionCloseOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var storedError: String?

    var errorDescription: String? {
        lock.lock()
        defer { lock.unlock() }
        return storedError
    }

    func finish(error: String?) {
        lock.lock()
        storedError = error
        lock.unlock()
    }
}

private struct LogRingBuffer {
    private let capacity: Int
    private var storage: [String] = []
    private var startIndex = 0

    init(capacity: Int) {
        self.capacity = max(1, capacity)
        self.storage.reserveCapacity(self.capacity)
    }

    mutating func append(_ line: String) {
        if storage.count < capacity {
            storage.append(line)
        } else {
            storage[startIndex] = line
            startIndex = (startIndex + 1) % capacity
        }
    }

    mutating func removeAll() {
        storage.removeAll(keepingCapacity: false)
        startIndex = 0
    }

    func suffix(_ limit: Int) -> [String] {
        let requested = min(max(limit, 0), storage.count)
        guard requested > 0 else {
            return []
        }
        if storage.count < capacity {
            return Array(storage.suffix(requested))
        }
        let first = (startIndex + storage.count - requested) % storage.count
        return (0..<requested).map { offset in
            storage[(first + offset) % storage.count]
        }
    }
}

/// Supervises the privileged `sing-box` child process and all configuration,
/// logging, crash-recovery, and rule-set operations.
final class ProcessSupervisor: @unchecked Sendable {
    private static let logCapacity = 500
    private static let maxLogLineBytes = 2048
    private static let maxRuleSetBytes = 4 * 1024 * 1024
    private static let cacheResetThresholdBytes: UInt64 = 16 * 1024 * 1024
    private static let defaultClashAPIPort = 19090
    private static let maxAutomaticRestarts = 3

    private let singBoxPath: String
    private let runDir: String
    private let ruleSetsDir: String
    private let activeConfigPath: String
    private let networkRecovery: NetworkRecovery
    private let daemonStartUptime = ProcessInfo.processInfo.systemUptime

    private let lifecycleLock = NSLock()
    private let stateLock = NSLock()
    private var expiryTask: Task<Void, Never>? // lifecycleLock
    private let ruleSetLock = NSLock()
    private let controlQueue = DispatchQueue(
        label: "com.nativevpn.daemon.supervisor-control"
    )
    private let childIOQueue = DispatchQueue(
        label: "com.nativevpn.daemon.child-io",
        attributes: .concurrent
    )

    // All mutable properties below are protected by stateLock.
    private var routeVersion: UUID?
    private var temporaryRoute: TemporaryRoute?
    private var routeUnconfirmed = false
    private var currentChild: SpawnedChild?
    private var acceptedLogChildID: UInt64?
    private var nextChildID: UInt64 = 0
    private var isRunning = false
    private var desiredRunning = false
    private var generation: UInt64 = 0
    private var restartAttempts = 0
    private var pendingRestart: DispatchWorkItem?
    private var clashAPIPort: Int?
    private var clashAPISecret: String?
    private var lastError: String?
    private var singBoxVersion: String?
    private var memoryLimitMB = 96
    private var gogc = 50
    private var reportedMemoryWarningGeneration: UInt64?
    private var recentLogLines = LogRingBuffer(
        capacity: ProcessSupervisor.logCapacity
    )

    init(
        singBoxPath: String,
        runDir: String,
        ruleSetsDir: String,
        networkRecovery: NetworkRecovery
    ) throws {
        let standardizedSingBox = URL(fileURLWithPath: singBoxPath)
            .standardizedFileURL
            .path
        let standardizedRunDir = URL(fileURLWithPath: runDir)
            .standardizedFileURL
            .path
        let standardizedRuleSetsDir = URL(fileURLWithPath: ruleSetsDir)
            .standardizedFileURL
            .path

        self.singBoxPath = standardizedSingBox
        self.runDir = standardizedRunDir
        self.ruleSetsDir = standardizedRuleSetsDir
        self.activeConfigPath = standardizedRunDir + "/active.json"
        self.networkRecovery = networkRecovery

        try SecureFileIO.ensureDirectory(standardizedRunDir, mode: 0o700)
        try SecureFileIO.ensureDirectory(standardizedRuleSetsDir, mode: 0o755)

        networkRecovery.setCallbacks(
            log: { [weak self] message in
                self?.appendDaemonLog(message)
            },
            onNetworkOrWakeChanged: { [weak self] in
                self?.handleNetworkOrWakeChanged()
            }
        )

        // Restore any leftover crash state before even querying the core binary.
        _ = networkRecovery.recoverIfNeeded()

        if let version = Self.fetchSingBoxVersion(singBoxPath: standardizedSingBox) {
            stateLock.lock()
            singBoxVersion = version
            stateLock.unlock()
            appendDaemonLog("sing-box version \(version)")
        } else {
            appendDaemonLog("warning: unable to query sing-box version")
        }
    }

    // MARK: - Public API

    @discardableResult
    func start(_ payload: StartPayload) throws -> DaemonStatus {
        try beginSession(payload, operation: "start")
    }

    @discardableResult
    func reload(_ payload: StartPayload) throws -> DaemonStatus {
        try beginSession(payload, operation: "reload")
    }

    @discardableResult
    func stop() -> DaemonStatus {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        retireTemporaryLocked()
        appendDaemonLog("stop requested")

        stateLock.lock()
        pendingRestart?.cancel()
        pendingRestart = nil
        generation &+= 1
        desiredRunning = false
        let child = currentChild
        currentChild = nil
        isRunning = false
        stateLock.unlock()

        if let child {
            terminate(child)
        }

        networkRecovery.cleanupAfterStop()

        stateLock.lock()
        clashAPIPort = nil
        clashAPISecret = nil
        lastError = nil
        restartAttempts = 0
        stateLock.unlock()

        appendDaemonLog("stopped")
        stateLock.lock()
        recentLogLines.removeAll()
        stateLock.unlock()
        return status()
    }

    func status() -> DaemonStatus {
        stateLock.lock()
        let running = isRunning && currentChild != nil
        let corePID = running ? currentChild?.pid : nil
        let sessionActive = running || desiredRunning
        let port = sessionActive ? clashAPIPort : nil
        let secret = sessionActive ? clashAPISecret : nil
        let error = lastError
        let version = singBoxVersion
        let routeState = (routeVersion, temporaryRoute, routeUnconfirmed)
        let sessionGeneration = generation
        let configuredMemoryLimitMB = memoryLimitMB
        stateLock.unlock()

        let coreFootprint = corePID.map {
            MemoryMetrics.processPhysFootprintBytes(pid: $0)
        } ?? 0
        let daemonFootprint = MemoryMetrics.currentProcessPhysFootprintBytes()
        let memoryLimitBytes = UInt64(configuredMemoryLimitMB) * 1024 * 1024
        let memoryWarningThreshold = memoryLimitBytes + (memoryLimitBytes / 4)
        if coreFootprint > memoryWarningThreshold {
            stateLock.lock()
            let shouldWarn = reportedMemoryWarningGeneration != sessionGeneration
            if shouldWarn {
                reportedMemoryWarningGeneration = sessionGeneration
            }
            stateLock.unlock()
            if shouldWarn {
                let coreMiB = Double(coreFootprint) / Double(1024 * 1024)
                appendDaemonLog(
                    String(
                        format: "warning: sing-box phys_footprint %.1f MiB exceeds 125%% of configured memory limit %d MiB",
                        coreMiB,
                        configuredMemoryLimitMB
                    )
                )
            }
        }
        let uptime = max(
            0,
            ProcessInfo.processInfo.systemUptime - daemonStartUptime
        )

        var result = DaemonStatus(
            isRunning: running,
            corePID: corePID,
            daemonPID: getpid(),
            uptimeSeconds: uptime,
            corePhysFootprintBytes: coreFootprint,
            daemonPhysFootprintBytes: daemonFootprint,
            clashAPIPort: port,
            clashAPISecret: secret,
            activeInterface: networkRecovery.activeInterface,
            lastError: error,
            singBoxVersion: version
        )
        result.routeVersion = routeState.0
        result.temporaryRoute = routeState.1
        result.routeUnconfirmed = routeState.2
        return result
    }

    func recentLogs(limit: Int) -> [String] {
        let requested = min(max(limit, 0), Self.logCapacity)
        guard requested > 0 else {
            return []
        }
        stateLock.lock()
        defer { stateLock.unlock() }
        return recentLogLines.suffix(requested)
    }

    @discardableResult
    func flushConnections() throws -> DaemonStatus {
        let session = activeClashSession(requireRunning: true)
        guard let session else {
            return status()
        }

        var lastFailure = "Clash API is not reachable"
        for attempt in 0..<3 {
            if let failure = closeAllConnectionsOnce(
                port: session.port,
                secret: session.secret,
                timeout: 3
            ) {
                lastFailure = failure
                if attempt < 2 {
                    usleep(150_000)
                }
            } else {
                appendDaemonLog("flushed sing-box connections via Clash API")
                return status()
            }
        }
        throw ProcessSupervisorError.clashAPIError(lastFailure)
    }

    func installRuleSet(name: String, data: Data) throws {
        guard Self.isValidRuleSetName(name) else {
            throw ProcessSupervisorError.ruleSetRejected(
                "invalid name '\(name)'; expected ^[a-zA-Z0-9._-]+\\.srs$ without '..' or '/'"
            )
        }
        guard data.count <= Self.maxRuleSetBytes else {
            throw ProcessSupervisorError.ruleSetRejected(
                "file exceeds 4 MiB limit (\(data.count) bytes)"
            )
        }
        guard data.count >= 3 else {
            throw ProcessSupervisorError.ruleSetRejected(
                "file is too short to contain SRS magic bytes"
            )
        }
        let prefix = Array(data.prefix(3))
        guard prefix == [0x53, 0x52, 0x53] else {
            throw ProcessSupervisorError.ruleSetRejected(
                "missing SRS magic bytes (0x53 0x52 0x53)"
            )
        }

        ruleSetLock.lock()
        defer { ruleSetLock.unlock() }

        do {
            try SecureFileIO.ensureDirectory(ruleSetsDir, mode: 0o755)
            let destination = ruleSetsDir + "/" + name
            try SecureFileIO.writeAtomically(
                data,
                to: destination,
                mode: 0o644
            )
        } catch {
            throw ProcessSupervisorError.ruleSetWriteFailed(
                error.localizedDescription
            )
        }
        appendDaemonLog("installed rule set \(name) (\(data.count) bytes)")
    }

    func logDaemonMessage(_ message: String) {
        appendDaemonLog(message)
    }

    // lifecycleLock serializes agent reloads, normal configuration changes and restarts.
    // active.json is ALWAYS the permanent profile. Only the initial spawn uses a
    // checked temporary file. Crash recovery and manual reload retire the lease.
    func applyTemporary(_ lease: TemporaryRoute, expected: UUID) throws {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        let current = status()
        guard current.isRunning, current.routeVersion == expected, current.temporaryRoute == nil,
              current.routeUnconfirmed != true, (0...3600).contains(lease.expiresAt.timeIntervalSinceNow)
        else { throw ProcessSupervisorError.sessionCancelled }
        let base = try Data(contentsOf: URL(fileURLWithPath: activeConfigPath))
        let data = try RoutePolicy.overlay(lease, on: base)
        let path = try SecureFileIO.createTemporaryFile(in: runDir, prefix: "route.check", data: data, mode: 0o600)
        defer { try? SecureFileIO.removeIfExists(path) }
        guard CommandRunner.run(executable: singBoxPath, arguments: ["check", "-c", path], timeout: 10).succeeded,
              lease.expiresAt > Date() else { throw ProcessSupervisorError.configValidationFailed("temporary route") }
        stateLock.withLock {
            temporaryRoute = lease
            routeUnconfirmed = true
        }
        let deadline = RouteDeadline(expiresAt: lease.expiresAt)
        expiryTask = deadline.schedule { [weak self] in
            try self?.removeTemporary(lease.id, fromTimer: true)
        }
        do {
            try reloadRouteLocked(configPath: path)
            guard !deadline.expired() else { throw ProcessSupervisorError.sessionCancelled }
            stateLock.withLock { routeUnconfirmed = false }
        } catch {
            try restorePermanentLocked()
            throw error
        }
    }

    func removeTemporary(_ id: UUID, fromTimer: Bool = false) throws {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        guard stateLock.withLock({ temporaryRoute?.id == id }) else { return }
        try restorePermanentLocked(fromTimer: fromTimer)
    }

    private func restorePermanentLocked(fromTimer: Bool = false) throws {
        stateLock.withLock { routeUnconfirmed = true }
        do {
            try reloadRouteLocked(configPath: activeConfigPath)
            retireTemporaryLocked()
        } catch {
            recordLastError("Temporary route rollback unconfirmed")
            // An early removal must not wait for the original TTL after a failed
            // spawn. Timer callbacks already retry on failure, so keep one timer.
            if !fromTimer, let id = stateLock.withLock({ temporaryRoute?.id }) {
                expiryTask?.cancel()
                expiryTask = RouteDeadline(expiresAt: Date()).schedule { [weak self] in
                    try self?.removeTemporary(id, fromTimer: true)
                }
            }
            throw error
        }
    }

    private func retireTemporaryLocked() {
        expiryTask?.cancel()
        expiryTask = nil
        stateLock.withLock {
            temporaryRoute = nil
            routeUnconfirmed = false
        }
    }

    private func reloadRouteLocked(configPath: String) throws {
        stateLock.lock()
        guard desiredRunning, let port = clashAPIPort, let secret = clashAPISecret else {
            stateLock.unlock()
            throw ProcessSupervisorError.sessionCancelled
        }
        pendingRestart?.cancel()
        pendingRestart = nil
        generation &+= 1
        let expected = generation
        let child = currentChild
        currentChild = nil
        isRunning = false
        stateLock.unlock()
        if let child, child.exitInfo == nil {
            terminate(child)
            guard child.exitInfo != nil else {
                // A retry must reap this process before it can launch a replacement.
                stateLock.withLock { if child.exitInfo == nil { currentChild = child } }
                throw ProcessSupervisorError.processStopTimedOut(pid: child.pid)
            }
        }
        try launchCurrentSessionLocked(expectedGeneration: expected, configPath: configPath)
        let client = ClashAPIClient(port: port, secret: secret)
        let completed = DispatchSemaphore(value: 0)
        let task = Task.detached {
            while !Task.isCancelled {
                if (try? await client.fetchTrafficTotals()) != nil {
                    completed.signal()
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { task.cancel() }
        guard completed.wait(timeout: .now() + 5) == .success,
              stateLock.withLock({ generation == expected && isRunning }) else {
            throw ProcessSupervisorError.clashAPITimeout
        }
    }

    // MARK: - Session Preparation

    private func beginSession(
        _ payload: StartPayload,
        operation: String
    ) throws -> DaemonStatus {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        appendDaemonLog("\(operation) requested")

        let prepared: PreparedSession
        do {
            prepared = try prepareSession(payload)
        } catch {
            recordLastError(error.localizedDescription)
            appendDaemonLog("\(operation) rejected: \(error.localizedDescription)")
            throw error
        }

        do {
            try replaceSessionLocked(with: prepared)
            retireTemporaryLocked()
            stateLock.withLock {
                routeVersion = prepared.tunMode && !prepared.enableSystemProxy && payload.killSwitchEnabled != true ? UUID() : nil
            }
        } catch {
            recordLastError(error.localizedDescription)
            appendDaemonLog("\(operation) failed: \(error.localizedDescription)")
            throw error
        }
        return status()
    }

    private func prepareSession(_ payload: StartPayload) throws -> PreparedSession {
        try autoreleasepool {
            let rawRoot = Self.jsonRoot(from: payload.configJSON)

            let configuredPort = Self.configuredClashAPIPort(in: rawRoot)
            let clashPort: Int
            if let configuredPort, (1024...65535).contains(configuredPort) {
                clashPort = configuredPort
            } else {
                if let configuredPort {
                    appendDaemonLog(
                        "configured Clash API port \(configuredPort) is outside 1024...65535; using \(Self.defaultClashAPIPort)"
                    )
                }
                clashPort = Self.defaultClashAPIPort
            }

            let secret = try Self.generateClashAPISecret()
            let sanitized = try ConfigSanitizer.sanitize(
                payload.configJSON,
                enforcedPort: clashPort,
                enforcedSecret: secret,
                enforcedCachePath: runDir + "/cache.db",
                allowedRuleSetDirectory: ruleSetsDir
            )

            let metadata = sanitized.metadata
            let configDataToCheck: Data
            if metadata.hasTUN {
                let upstreamDNS = networkRecovery.detectSystemUpstreamDNS() ?? "77.88.8.8"
                appendDaemonLog("resolved TUN upstream DNS: \(upstreamDNS)")
                configDataToCheck = Self.rewriteLocalDNSServers(
                    in: sanitized.data,
                    upstreamDNS: upstreamDNS
                )
            } else {
                configDataToCheck = sanitized.data
            }

            let systemProxyPort = try Self.resolveSystemProxyPort(
                payload: payload,
                mixedInboundPort: metadata.mixedProxyPort
            )
            let memoryLimit = CoreMemoryPolicy.clampedMemoryLimitMB(
                payload.memoryLimitMB
            )
            let gogc = CoreMemoryPolicy.clampedGOGC(payload.gogc)

            let temporaryPath = try SecureFileIO.createTemporaryFile(
                in: runDir,
                prefix: "active.json.check",
                data: configDataToCheck,
                mode: 0o600
            )

            var checkEnvironment = ProcessInfo.processInfo.environment
            checkEnvironment["GOMEMLIMIT"] = "48MiB"
            checkEnvironment["GOGC"] = "50"
            let checkResult = CommandRunner.run(
                executable: singBoxPath,
                arguments: ["check", "-c", temporaryPath],
                environment: checkEnvironment,
                timeout: 15
            )
            guard checkResult.succeeded else {
                try? SecureFileIO.removeIfExists(temporaryPath)
                let output = checkResult.output
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let clipped = String(output.prefix(2000))
                let detail = clipped.isEmpty
                    ? checkResult.diagnosticDescription
                    : "\(checkResult.diagnosticDescription): \(clipped)"
                throw ProcessSupervisorError.configValidationFailed(detail)
            }

            do {
                try SecureFileIO.atomicReplace(
                    temporaryPath: temporaryPath,
                    destination: activeConfigPath
                )
            } catch {
                try? SecureFileIO.removeIfExists(temporaryPath)
                throw error
            }

            if !checkResult.output.isEmpty {
                appendDaemonLog("sing-box check completed with diagnostics")
            }

            return PreparedSession(
                clashAPIPort: metadata.clashAPIPort,
                clashAPISecret: secret,
                tunMode: metadata.hasTUN,
                enableSystemProxy: payload.enableSystemProxy,
                systemProxyPort: systemProxyPort,
                memoryLimitMB: memoryLimit,
                gogc: gogc
            )
        }
    }

    private func replaceSessionLocked(
        with prepared: PreparedSession
    ) throws {
        stateLock.lock()
        pendingRestart?.cancel()
        pendingRestart = nil
        desiredRunning = false
        generation &+= 1
        let oldChild = currentChild
        currentChild = nil
        isRunning = false
        stateLock.unlock()

        if let oldChild {
            terminate(oldChild)
        }
        networkRecovery.cleanupAfterStop()

        stateLock.lock()
        clashAPIPort = prepared.clashAPIPort
        clashAPISecret = prepared.clashAPISecret
        memoryLimitMB = prepared.memoryLimitMB
        gogc = prepared.gogc
        desiredRunning = true
        restartAttempts = 0
        lastError = nil
        let expectedGeneration = generation
        stateLock.unlock()

        do {
            try networkRecovery.activateSession(
                systemProxyEnabled: prepared.enableSystemProxy,
                tunMode: prepared.tunMode,
                proxyPort: prepared.systemProxyPort
            )
            try launchCurrentSessionLocked(
                expectedGeneration: expectedGeneration
            )
        } catch {
            stateLock.lock()
            if generation == expectedGeneration {
                desiredRunning = false
                generation &+= 1
            }
            let failedChild = currentChild
            currentChild = nil
            isRunning = false
            pendingRestart?.cancel()
            pendingRestart = nil
            clashAPIPort = nil
            clashAPISecret = nil
            stateLock.unlock()

            if let failedChild {
                terminate(failedChild)
            }
            networkRecovery.cleanupAfterStop()
            throw error
        }
    }

    // MARK: - Child Process Lifecycle

    private func launchCurrentSessionLocked(
        expectedGeneration: UInt64, configPath: String? = nil
    ) throws {
        stateLock.lock()
        guard desiredRunning, generation == expectedGeneration else {
            stateLock.unlock()
            throw ProcessSupervisorError.sessionCancelled
        }
        let memoryLimit = memoryLimitMB
        let gogcValue = gogc
        let port = clashAPIPort
        stateLock.unlock()

        removeOversizedCacheIfNeeded()
        let child = try spawnChild(
            memoryLimitMB: memoryLimit,
            gogc: gogcValue, configPath: configPath ?? activeConfigPath
        )

        stateLock.lock()
        guard desiredRunning, generation == expectedGeneration else {
            stateLock.unlock()
            _ = kill(child.pid, SIGTERM)
            throw ProcessSupervisorError.sessionCancelled
        }
        currentChild = child
        acceptedLogChildID = child.id
        isRunning = true
        lastError = nil
        stateLock.unlock()

        startChildMonitoring(child)
        appendDaemonLog(
            "started sing-box pid=\(child.pid) clash_api_port=\(port ?? 0)"
        )
    }

    private func removeOversizedCacheIfNeeded() {
        let cachePath = runDir + "/cache.db"
        guard let attributes = try? FileManager.default.attributesOfItem(
            atPath: cachePath
        ),
        let fileSize = attributes[.size] as? NSNumber,
        fileSize.uint64Value > Self.cacheResetThresholdBytes else {
            return
        }

        do {
            try FileManager.default.removeItem(atPath: cachePath)
            appendDaemonLog(
                "removed oversized cache.db (\(fileSize.uint64Value) bytes)"
            )
        } catch {
            appendDaemonLog(
                "warning: failed to remove oversized cache.db: \(error.localizedDescription)"
            )
        }
    }

    private func spawnChild(
        memoryLimitMB: Int,
        gogc: Int, configPath: String
    ) throws -> SpawnedChild {
        var pipeFDs: [Int32] = [-1, -1]
        guard Darwin.pipe(&pipeFDs) == 0 else {
            throw ProcessSupervisorError.processSpawnFailed(
                code: errno,
                message: String(cString: strerror(errno))
            )
        }

        var readFD = pipeFDs[0]
        var writeFD = pipeFDs[1]
        CommandRunner.normalizePipeDescriptors(
            readFD: &readFD,
            writeFD: &writeFD
        )
        CommandRunner.setCloseOnExec(readFD)
        CommandRunner.setCloseOnExec(writeFD)

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            let code = errno
            Darwin.close(readFD)
            Darwin.close(writeFD)
            throw ProcessSupervisorError.processSpawnFailed(
                code: code,
                message: String(cString: strerror(code))
            )
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else {
            let code = errno
            Darwin.close(readFD)
            Darwin.close(writeFD)
            throw ProcessSupervisorError.processSpawnFailed(
                code: code,
                message: String(cString: strerror(code))
            )
        }
        defer { posix_spawnattr_destroy(&attributes) }

        CommandRunner.configureFileActions(
            &actions,
            stdinPath: "/dev/null",
            outputFD: writeFD,
            closeReadFD: readFD
        )
        CommandRunner.configureSpawnAttributes(&attributes)

        var environment = ProcessInfo.processInfo.environment
        environment["GOMEMLIMIT"] = "\(CoreMemoryPolicy.softGoMemoryLimitMiB(for: memoryLimitMB))MiB"
        environment["GOGC"] = "\(CoreMemoryPolicy.clampedGOGC(gogc))"
        let environmentStrings = environment
            .map { "\($0.key)=\($0.value)" }
            .sorted()

        let arguments = [
            singBoxPath,
            "run",
            "-c",
            configPath,
            "--disable-color",
        ]

        stateLock.lock()
        nextChildID &+= 1
        let childID = nextChildID
        stateLock.unlock()

        var pid: pid_t = 0
        let spawnStatus = CommandRunner.withSpawnStrings(arguments) { argv in
            CommandRunner.withSpawnStrings(environmentStrings) { envp in
                posix_spawn(
                    &pid,
                    singBoxPath,
                    &actions,
                    &attributes,
                    argv,
                    envp
                )
            }
        }

        Darwin.close(writeFD)
        guard spawnStatus == 0 else {
            Darwin.close(readFD)
            throw ProcessSupervisorError.processSpawnFailed(
                code: spawnStatus,
                message: String(cString: strerror(spawnStatus))
            )
        }

        return SpawnedChild(id: childID, pid: pid, logReadFD: readFD)
    }

    private func startChildMonitoring(_ child: SpawnedChild) {
        let pid = child.pid
        childIOQueue.async { [weak self] in
            let outcome = Self.waitForProcess(pid: pid)
            let info: ChildExitInfo
            if let waitError = outcome.waitError {
                info = ChildExitInfo(
                    exitCode: nil,
                    terminationSignal: nil,
                    waitError: waitError
                )
            } else {
                let decoded = CommandRunner.decodeWaitStatus(outcome.rawStatus ?? -1)
                if let signal = decoded.signal {
                    info = ChildExitInfo(
                        exitCode: nil,
                        terminationSignal: signal,
                        waitError: nil
                    )
                } else {
                    info = ChildExitInfo(
                        exitCode: decoded.exitCode,
                        terminationSignal: nil,
                        waitError: nil
                    )
                }
            }

            child.markExited(info)
            self?.handleChildExit(child, info: info)
        }

        let readFD = child.logReadFD
        let childID = child.id
        childIOQueue.async { [weak self] in
            guard let self else {
                Darwin.close(readFD)
                return
            }
            Self.captureLogs(fd: readFD) { line in
                self.appendLogIfCurrent(line, childID: childID)
            }
        }
    }

    private static func waitForProcess(
        pid: Int32
    ) -> (rawStatus: Int32?, waitError: Int32?) {
        var rawStatus: Int32 = 0
        while true {
            let result = waitpid(pid, &rawStatus, 0)
            if result == pid {
                return (rawStatus, nil)
            }
            if result < 0 && errno == EINTR {
                continue
            }
            return (nil, errno)
        }
    }

    private static func captureLogs(
        fd: Int32,
        sink: @escaping @Sendable (String) -> Void
    ) {
        defer { Darwin.close(fd) }

        var pending: [UInt8] = []
        pending.reserveCapacity(256)
        var truncated = false
        var chunk = [UInt8](repeating: 0, count: 4096)

        func flushPending() {
            guard !pending.isEmpty || truncated else {
                return
            }
            var line = String(decoding: pending, as: UTF8.self)
            if truncated {
                line += " [truncated]"
            }
            pending.removeAll(keepingCapacity: true)
            truncated = false
            sink(line)
        }

        while true {
            let count: Int = autoreleasepool {
                let count = chunk.withUnsafeMutableBytes { rawBuffer in
                    Darwin.read(fd, rawBuffer.baseAddress, rawBuffer.count)
                }
                if count > 0 {
                    for byte in chunk[0..<count] {
                        if byte == 0x0A {
                            flushPending()
                        } else if byte != 0x0D {
                            if pending.count < maxLogLineBytes {
                                pending.append(byte)
                            } else {
                                truncated = true
                            }
                        }
                    }
                }
                return count
            }
            if count > 0 {
                continue
            }
            if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                break
            }
        }
        autoreleasepool {
            flushPending()
        }
    }

    private func handleChildExit(
        _ child: SpawnedChild,
        info: ChildExitInfo
    ) {
        appendDaemonLog(
            "sing-box pid=\(child.pid) \(info.summary)"
        )

        var restartPlan: (
            workItem: DispatchWorkItem,
            attempt: Int,
            delay: TimeInterval
        )?
        var exhaustedGeneration: UInt64?

        stateLock.lock()
        guard let current = currentChild, current.id == child.id else {
            stateLock.unlock()
            return
        }
        currentChild = nil
        isRunning = false
        if temporaryRoute != nil { routeUnconfirmed = true }
        lastError = "sing-box exited unexpectedly: \(info.summary)"

        if desiredRunning {
            if restartAttempts < Self.maxAutomaticRestarts {
                restartAttempts += 1
                let attempt = restartAttempts
                generation &+= 1
                let expectedGeneration = generation
                let delay = min(30.0, pow(2.0, Double(attempt - 1)))
                let workItem = DispatchWorkItem { [weak self] in
                    self?.performAutomaticRestart(
                        expectedGeneration: expectedGeneration,
                        attempt: attempt
                    )
                }
                pendingRestart?.cancel()
                pendingRestart = workItem
                restartPlan = (workItem, attempt, delay)
            } else {
                desiredRunning = false
                generation &+= 1
                exhaustedGeneration = generation
                pendingRestart?.cancel()
                pendingRestart = nil
            }
        }
        stateLock.unlock()

        if let restartPlan {
            appendDaemonLog(
                "scheduling automatic restart \(restartPlan.attempt)/\(Self.maxAutomaticRestarts) in \(restartPlan.delay)s"
            )
            controlQueue.asyncAfter(
                deadline: .now() + restartPlan.delay,
                execute: restartPlan.workItem
            )
        }

        if let exhaustedGeneration {
            appendDaemonLog(
                "automatic restart limit reached (\(Self.maxAutomaticRestarts))"
            )
            controlQueue.asyncAfter(deadline: .now() + .milliseconds(20)) {
                [weak self] in
                self?.finalizeExhaustedSession(
                    expectedGeneration: exhaustedGeneration
                )
            }
        }
    }

    private func performAutomaticRestart(
        expectedGeneration: UInt64,
        attempt: Int
    ) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        stateLock.lock()
        guard desiredRunning,
              generation == expectedGeneration,
              restartAttempts == attempt,
              currentChild == nil else {
            stateLock.unlock()
            return
        }
        pendingRestart = nil
        let port = clashAPIPort
        stateLock.unlock()

        // An automatic restart during a lease is also a rollback. Wait for
        // engine readiness and use the same retry path as manual removal.
        if stateLock.withLock({ temporaryRoute != nil }) {
            do { try restorePermanentLocked() }
            catch { appendDaemonLog("temporary route recovery pending") }
            return
        }

        do {
            try launchCurrentSessionLocked(
                expectedGeneration: expectedGeneration
            )
            appendDaemonLog(
                "sing-box automatically restarted (attempt \(attempt)/\(Self.maxAutomaticRestarts), clash_api_port=\(port ?? 0))"
            )
        } catch {
            let message = error.localizedDescription
            appendDaemonLog(
                "automatic restart \(attempt)/\(Self.maxAutomaticRestarts) failed: \(message)"
            )

            var nextPlan: (
                workItem: DispatchWorkItem,
                attempt: Int,
                delay: TimeInterval
            )?
            var exhaustedGeneration: UInt64?

            stateLock.lock()
            if desiredRunning, generation == expectedGeneration {
                lastError = "Automatic restart failed: \(message)"
                if restartAttempts < Self.maxAutomaticRestarts {
                    restartAttempts += 1
                    let nextAttempt = restartAttempts
                    generation &+= 1
                    let nextGeneration = generation
                    let delay = min(
                        30.0,
                        pow(2.0, Double(nextAttempt - 1))
                    )
                    let workItem = DispatchWorkItem { [weak self] in
                        self?.performAutomaticRestart(
                            expectedGeneration: nextGeneration,
                            attempt: nextAttempt
                        )
                    }
                    pendingRestart?.cancel()
                    pendingRestart = workItem
                    nextPlan = (workItem, nextAttempt, delay)
                } else {
                    desiredRunning = false
                    generation &+= 1
                    exhaustedGeneration = generation
                    pendingRestart?.cancel()
                    pendingRestart = nil
                }
            }
            stateLock.unlock()

            if let nextPlan {
                appendDaemonLog(
                    "scheduling automatic restart \(nextPlan.attempt)/\(Self.maxAutomaticRestarts) in \(nextPlan.delay)s"
                )
                controlQueue.asyncAfter(
                    deadline: .now() + nextPlan.delay,
                    execute: nextPlan.workItem
                )
            } else if let exhaustedGeneration {
                finalizeExhaustedSessionLocked(
                    expectedGeneration: exhaustedGeneration
                )
            }
        }
    }

    private func finalizeExhaustedSession(
        expectedGeneration: UInt64
    ) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        finalizeExhaustedSessionLocked(
            expectedGeneration: expectedGeneration
        )
    }

    private func finalizeExhaustedSessionLocked(
        expectedGeneration: UInt64
    ) {
        stateLock.lock()
        guard !desiredRunning,
              generation == expectedGeneration,
              currentChild == nil else {
            stateLock.unlock()
            return
        }
        clashAPIPort = nil
        clashAPISecret = nil
        pendingRestart?.cancel()
        pendingRestart = nil
        restartAttempts = 0
        isRunning = false
        stateLock.unlock()

        retireTemporaryLocked()
        networkRecovery.cleanupAfterStop()
        appendDaemonLog(
            "automatic restart exhausted; network state restored"
        )
    }

    private func terminate(_ child: SpawnedChild) {
        if kill(child.pid, SIGTERM) != 0, errno != ESRCH {
            appendDaemonLog(
                "warning: failed to send SIGTERM to pid \(child.pid): \(String(cString: strerror(errno)))"
            )
        }

        if child.waitForExit(timeout: 3.0) {
            return
        }

        appendDaemonLog(
            "sing-box pid \(child.pid) did not exit after SIGTERM; sending SIGKILL"
        )
        if kill(child.pid, SIGKILL) != 0, errno != ESRCH {
            appendDaemonLog(
                "warning: failed to send SIGKILL to pid \(child.pid): \(String(cString: strerror(errno)))"
            )
        }
        if !child.waitForExit(timeout: 2.0) {
            appendDaemonLog(
                "warning: sing-box pid \(child.pid) could not be reaped after SIGKILL"
            )
        }
    }

    // MARK: - Clash API

    private func activeClashSession(
        requireRunning: Bool
    ) -> (port: Int, secret: String)? {
        stateLock.lock()
        defer { stateLock.unlock() }
        if requireRunning && !isRunning {
            return nil
        }
        guard let port = clashAPIPort, let secret = clashAPISecret else {
            return nil
        }
        return (port, secret)
    }

    private func closeAllConnectionsOnce(
        port: Int,
        secret: String,
        timeout: TimeInterval
    ) -> String? {
        let semaphore = DispatchSemaphore(value: 0)
        let outcome = ConnectionCloseOutcome()
        let client = ClashAPIClient(port: port, secret: secret)

        Task {
            do {
                try await client.closeAllConnections()
                outcome.finish(error: nil)
            } catch {
                outcome.finish(error: error.localizedDescription)
            }
            semaphore.signal()
        }

        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            return "request timed out"
        }
        return outcome.errorDescription
    }

    private func handleNetworkOrWakeChanged() {
        guard let session = activeClashSession(requireRunning: true) else {
            return
        }
        let client = ClashAPIClient(
            port: session.port,
            secret: session.secret
        )
        Task { [weak self] in
            do {
                try await client.closeAllConnections()
                self?.appendDaemonLog(
                    "closed active sing-box connections after network/wake change"
                )
            } catch {
                self?.appendDaemonLog(
                    "network/wake connection flush failed: \(error.localizedDescription)"
                )
            }
        }
    }

    // MARK: - Logging

    private func appendDaemonLog(_ message: String) {
        appendLog("[daemon] \(message)")
    }

    private func appendLog(_ rawLine: String) {
        guard let normalized = Self.normalizeLogLine(rawLine) else {
            return
        }
        stateLock.lock()
        recentLogLines.append(normalized)
        stateLock.unlock()
    }

    private func appendLogIfCurrent(_ rawLine: String, childID: UInt64) {
        guard let normalized = Self.normalizeLogLine(rawLine) else {
            return
        }
        stateLock.lock()
        if currentChild?.id == childID || acceptedLogChildID == childID {
            recentLogLines.append(normalized)
        }
        stateLock.unlock()
    }

    private func recordLastError(_ message: String) {
        let stored = Self.truncateUTF8(
            message.replacingOccurrences(of: "\n", with: " "),
            maxBytes: 1024
        )
        stateLock.lock()
        lastError = stored
        stateLock.unlock()
    }

    private static func normalizeLogLine(_ line: String) -> String? {
        var cleaned = ""
        cleaned.reserveCapacity(min(line.utf8.count, maxLogLineBytes))
        for scalar in line.unicodeScalars {
            if scalar.value == 0x0A || scalar.value == 0x0D {
                cleaned.append(" ")
            } else if scalar.value < 0x20 || scalar.value == 0x7F {
                cleaned.append(" ")
            } else {
                cleaned.unicodeScalars.append(scalar)
            }
        }
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        return truncateUTF8(trimmed, maxBytes: maxLogLineBytes)
    }

    private static func truncateUTF8(
        _ string: String,
        maxBytes: Int
    ) -> String {
        guard string.utf8.count > maxBytes else {
            return string
        }
        let suffix = " [truncated]"
        let budget = max(0, maxBytes - suffix.utf8.count)
        var result = ""
        result.reserveCapacity(budget)
        var used = 0
        for character in string {
            let characterBytes = String(character).utf8.count
            if used + characterBytes > budget {
                break
            }
            result.append(character)
            used += characterBytes
        }
        return result + suffix
    }

    // MARK: - Configuration Helpers

    private static func jsonRoot(from data: Data) -> [String: Any]? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            return nil
        }
        return root
    }

    private static func rewriteLocalDNSServers(
        in data: Data,
        upstreamDNS: String
    ) -> Data {
        guard var root = jsonRoot(from: data),
              var dns = root["dns"] as? [String: Any],
              var servers = dns["servers"] as? [[String: Any]] else {
            return data
        }

        var modified = false
        for index in servers.indices {
            guard (servers[index]["type"] as? String) == "local",
                  let tag = servers[index]["tag"] as? String else {
                continue
            }
            servers[index] = [
                "type": "udp",
                "tag": tag,
                "server": upstreamDNS,
                "server_port": 53,
            ]
            modified = true
        }

        guard modified else {
            return data
        }
        dns["servers"] = servers
        root["dns"] = dns
        return (try? JSONSerialization.data(
            withJSONObject: root,
            options: [.sortedKeys, .withoutEscapingSlashes]
        )) ?? data
    }

    private static func configuredClashAPIPort(
        in root: [String: Any]?
    ) -> Int? {
        guard
            let experimental = root?["experimental"] as? [String: Any],
            let clashAPI = experimental["clash_api"] as? [String: Any],
            let controller = clashAPI["external_controller"] as? String
        else {
            return nil
        }
        let trimmed = controller.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmed.isEmpty else {
            return nil
        }
        let portText: String
        if let colon = trimmed.lastIndex(of: ":") {
            portText = String(trimmed[trimmed.index(after: colon)...])
        } else {
            portText = trimmed
        }
        return Int(portText)
    }

    private static func resolveSystemProxyPort(
        payload: StartPayload,
        mixedInboundPort: Int?
    ) throws -> Int? {
        guard payload.enableSystemProxy else {
            return nil
        }
        if let requested = payload.systemProxyPort {
            guard (1...65535).contains(requested) else {
                throw ProcessSupervisorError.invalidSystemProxyPort(requested)
            }
            return requested
        }
        return mixedInboundPort ?? 2080
    }

    private static func generateClashAPISecret() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { rawBuffer -> OSStatus in
            guard let baseAddress = rawBuffer.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(
                kSecRandomDefault,
                rawBuffer.count,
                baseAddress
            )
        }
        guard status == errSecSuccess else {
            throw ProcessSupervisorError.secretGenerationFailed(status)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func fetchSingBoxVersion(
        singBoxPath: String
    ) -> String? {
        let result = CommandRunner.run(
            executable: singBoxPath,
            arguments: ["version"],
            timeout: 5
        )
        guard result.succeeded else {
            return nil
        }
        for rawLine in result.output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else {
                continue
            }
            if let range = line.range(
                of: "sing-box version ",
                options: [.caseInsensitive]
            ) {
                let version = line[range.upperBound...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !version.isEmpty {
                    return version
                }
            }
            return line
        }
        return nil
    }

    private static func isValidRuleSetName(_ name: String) -> Bool {
        guard !name.isEmpty,
              !name.contains("/"),
              !name.contains(".."),
              !name.contains(where: \.isNewline) else {
            return false
        }
        return name.range(
            of: #"^[a-zA-Z0-9._-]+\.srs$"#,
            options: .regularExpression
        ) != nil
    }
}
