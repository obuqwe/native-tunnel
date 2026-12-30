import Darwin
import Foundation
import SharedIPC
import VPNCore

enum DaemonServerError: Error, LocalizedError, Sendable {
    case socketPathTooLong(Int)
    case socketPathOccupied(String)
    case socketSetupFailed(operation: String, code: Int32)
    case alreadyStarted

    var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let length):
            return "Unix socket path is too long (\(length) UTF-8 bytes)"
        case .socketPathOccupied(let path):
            return "Refusing to replace non-socket path: \(path)"
        case .socketSetupFailed(let operation, let code):
            return "\(operation) failed: \(code) (\(String(cString: strerror(code))))"
        case .alreadyStarted:
            return "nativevpnd server has already been started"
        }
    }
}

final class DaemonServer: @unchecked Sendable {
    private static let daemonVersion = "1.0.0"
    private static let clientTimeoutSeconds: Int = 10

    private let socketPath: String
    private let allowedUID: uid_t?
    private let supervisor: ProcessSupervisor
    private let networkRecovery: NetworkRecovery
    private let killSwitch: KillSwitchManager

    private let lifecycleLock = NSLock()
    private let lifecycleOperationLock = NSLock()
    private let listenerQueue = DispatchQueue(
        label: "com.nativevpn.daemon.listener"
    )
    private let requestQueue = DispatchQueue(
        label: "com.nativevpn.daemon.requests",
        attributes: .concurrent
    )
    private let signalQueue = DispatchQueue(
        label: "com.nativevpn.daemon.signals"
    )

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var signalSources: [DispatchSourceSignal] = []
    private var started = false
    private var shuttingDown = false

    init(
        socketPath: String,
        allowedUID: uid_t?,
        supervisor: ProcessSupervisor,
        networkRecovery: NetworkRecovery
    ) {
        self.socketPath = URL(fileURLWithPath: socketPath)
            .standardizedFileURL
            .path
        self.allowedUID = allowedUID
        self.supervisor = supervisor
        self.networkRecovery = networkRecovery
        self.killSwitch = KillSwitchManager(
            log: { [weak supervisor] message in
                supervisor?.logDaemonMessage(message)
            }
        )
    }

    func start() throws {
        lifecycleLock.lock()
        guard !started else {
            lifecycleLock.unlock()
            throw DaemonServerError.alreadyStarted
        }
        started = true
        lifecycleLock.unlock()

        do {
            try setUpSocket()
        } catch {
            lifecycleLock.lock()
            started = false
            lifecycleLock.unlock()
            throw error
        }

        killSwitch.cleanupStaleAnchor()
        installSignalHandlers()
        networkRecovery.startMonitoring()
    }

    // MARK: - Socket Setup and Accept Loop

    private func setUpSocket() throws {
        let socketURL = URL(fileURLWithPath: socketPath)
        let directory = socketURL.deletingLastPathComponent().path
        try SecureFileIO.ensureDirectory(directory, mode: 0o755)

        var address = sockaddr_un()
        let pathCapacity = MemoryLayout.size(ofValue: address.sun_path)
        let pathBytes = Array(socketPath.utf8)
        guard !pathBytes.isEmpty, pathBytes.count < pathCapacity else {
            throw DaemonServerError.socketPathTooLong(pathBytes.count)
        }

        var existingInfo = stat()
        if lstat(socketPath, &existingInfo) == 0 {
            guard (existingInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFSOCK) else {
                throw DaemonServerError.socketPathOccupied(socketPath)
            }
            guard unlink(socketPath) == 0 else {
                throw DaemonServerError.socketSetupFailed(
                    operation: "unlink stale socket",
                    code: errno
                )
            }
        } else if errno != ENOENT {
            throw DaemonServerError.socketSetupFailed(
                operation: "inspect socket path",
                code: errno
            )
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DaemonServerError.socketSetupFailed(
                operation: "socket",
                code: errno
            )
        }

        var closeFD = true
        var unlinkSocket = false
        defer {
            if closeFD {
                Darwin.close(fd)
            }
            if unlinkSocket {
                _ = unlink(socketPath)
            }
        }

        CommandRunner.setCloseOnExec(fd)
        var noSigPipe: Int32 = 1
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &noSigPipe,
            socklen_t(MemoryLayout<Int32>.size)
        )

        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(
                to: UInt8.self,
                capacity: pathCapacity
            ) { bytes in
                for index in 0..<pathCapacity {
                    bytes[index] = 0
                }
                for (index, byte) in pathBytes.enumerated() {
                    bytes[index] = byte
                }
            }
        }

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(
                to: sockaddr.self,
                capacity: 1
            ) { sockaddrPointer in
                Darwin.bind(
                    fd,
                    sockaddrPointer,
                    socklen_t(MemoryLayout<sockaddr_un>.size)
                )
            }
        }
        guard bindResult == 0 else {
            throw DaemonServerError.socketSetupFailed(
                operation: "bind",
                code: errno
            )
        }
        unlinkSocket = true

        if geteuid() == 0, let allowedUID {
            guard chown(socketPath, allowedUID, gid_t.max) == 0 else {
                throw DaemonServerError.socketSetupFailed(
                    operation: "chown socket",
                    code: errno
                )
            }
        }
        guard chmod(socketPath, 0o600) == 0 else {
            throw DaemonServerError.socketSetupFailed(
                operation: "chmod socket",
                code: errno
            )
        }
        guard listen(fd, 128) == 0 else {
            throw DaemonServerError.socketSetupFailed(
                operation: "listen",
                code: errno
            )
        }

        let currentFlags = fcntl(fd, F_GETFL, 0)
        if currentFlags >= 0 {
            _ = fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK)
        }

        let source = DispatchSource.makeReadSource(
            fileDescriptor: fd,
            queue: listenerQueue
        )
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }

        lifecycleLock.lock()
        listenFD = fd
        acceptSource = source
        lifecycleLock.unlock()

        closeFD = false
        unlinkSocket = false
        source.resume()
    }

    private func acceptPendingConnections() {
        lifecycleLock.lock()
        let fd = listenFD
        lifecycleLock.unlock()
        guard fd >= 0 else {
            return
        }

        while true {
            let clientFD = Darwin.accept(fd, nil, nil)
            if clientFD < 0 {
                if errno == EINTR {
                    continue
                }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                }
                if errno == EBADF || errno == EINVAL {
                    return
                }
                let code = errno
                supervisor.logDaemonMessage(
                    "accept failed: \(code) (\(String(cString: strerror(code))))"
                )
                return
            }

            configureClientSocket(clientFD)
            guard let peerUID = Self.peerUID(for: clientFD) else {
                supervisor.logDaemonMessage(
                    "rejected IPC client: LOCAL_PEERCRED unavailable"
                )
                Darwin.close(clientFD)
                continue
            }
            guard isPeerUIDAllowed(peerUID) else {
                supervisor.logDaemonMessage(
                    "rejected IPC client with uid \(peerUID)"
                )
                Darwin.close(clientFD)
                continue
            }

            requestQueue.async { [weak self] in
                self?.handleClient(fd: clientFD)
            }
        }
    }

    private func configureClientSocket(_ fd: Int32) {
        CommandRunner.setCloseOnExec(fd)
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
        }

        var noSigPipe: Int32 = 1
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &noSigPipe,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var timeout = timeval(
            tv_sec: Self.clientTimeoutSeconds,
            tv_usec: 0
        )
        let timeoutSize = socklen_t(MemoryLayout<timeval>.size)
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &timeout,
            timeoutSize
        )
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_SNDTIMEO,
            &timeout,
            timeoutSize
        )
    }

    private static func peerUID(for fd: Int32) -> uid_t? {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        let result = getsockopt(
            fd,
            SOL_LOCAL,
            LOCAL_PEERCRED,
            &credentials,
            &length
        )
        guard result == 0,
              credentials.cr_version == UInt32(XUCRED_VERSION) else {
            return nil
        }
        return uid_t(credentials.cr_uid)
    }

    private func isPeerUIDAllowed(_ peerUID: uid_t) -> Bool {
        if geteuid() == 0 {
            if peerUID == 0 {
                return true
            }
            if let allowedUID {
                return peerUID == allowedUID
            }
            return false
        }
        if let allowedUID {
            return peerUID == allowedUID
        }
        return peerUID == geteuid()
    }

    // MARK: - Request Handling

    private func handleClient(fd: Int32) {
        defer { Darwin.close(fd) }

        autoreleasepool {
            do {
                let frame = try IPCFraming.readFrame(from: fd)
                let request: DaemonRequest
                do {
                    request = try JSONDecoder().decode(
                        DaemonRequest.self,
                        from: frame
                    )
                } catch {
                    writeResponse(
                        .error(
                            code: "invalid_request",
                            message: "Invalid IPC request: \(error.localizedDescription)"
                        ),
                        to: fd
                    )
                    return
                }

                let response = response(for: request)
                writeResponse(response, to: fd)
            } catch let error as IPCFramingError {
                switch error {
                case .payloadTooLarge, .invalidFrameLength:
                    writeResponse(
                        .error(
                            code: "invalid_frame",
                            message: error.localizedDescription
                        ),
                        to: fd
                    )
                case .unexpectedEOF, .posixError:
                    break
                }
            } catch {
                writeResponse(
                    .error(
                        code: "internal_error",
                        message: Self.clip(error.localizedDescription)
                    ),
                    to: fd
                )
            }
        }
    }

    private func response(for request: DaemonRequest) -> DaemonResponse {
        switch request {
        case .ping:
            return .pong(
                protocolVersion: IPCConstants.protocolVersion,
                daemonVersion: Self.daemonVersion
            )

        case .status:
            return .ok(currentStatus())

        case .start(let payload):
            do {
                return .ok(try handleSessionRequest(payload, reload: false))
            } catch {
                return errorResponse(for: error)
            }

        case .reload(let payload):
            do {
                return .ok(try handleSessionRequest(payload, reload: true))
            } catch {
                return errorResponse(for: error)
            }

        case .applyTemporary(let version, let lease):
            lifecycleOperationLock.lock()
            defer { lifecycleOperationLock.unlock() }
            guard !killSwitch.isActive else { return .error(code: "CONFLICT", message: "Kill Switch") }
            do {
                try supervisor.applyTemporary(lease, expected: version)
                return .ok(currentStatus())
            } catch { return errorResponse(for: error) }

        case .removeTemporary(let id):
            lifecycleOperationLock.lock()
            defer { lifecycleOperationLock.unlock() }
            do {
                try supervisor.removeTemporary(id)
                return .ok(currentStatus())
            } catch { return errorResponse(for: error) }

        case .stop:
            return .ok(handleStop())

        case .resetKillSwitch:
            return handleResetKillSwitch()

        case .recentLogs(let limit):
            return .logs(supervisor.recentLogs(limit: limit))

        case .flushConnections:
            do {
                _ = try supervisor.flushConnections()
                return .ok(currentStatus())
            } catch {
                return errorResponse(for: error)
            }

        case .installRuleSet(let name, let data):
            do {
                try supervisor.installRuleSet(name: name, data: data)
                return .ok(currentStatus())
            } catch {
                return errorResponse(for: error)
            }
        }
    }

    private func currentStatus() -> DaemonStatus {
        var status = supervisor.status()
        status.killSwitchActive = killSwitch.isActive
        return status
    }

    private func handleSessionRequest(
        _ payload: StartPayload,
        reload: Bool
    ) throws -> DaemonStatus {
        lifecycleOperationLock.lock()
        defer { lifecycleOperationLock.unlock() }

        var status = reload
            ? try supervisor.reload(payload)
            : try supervisor.start(payload)

        do {
            if payload.killSwitchEnabled == true {
                try killSwitch.enable(
                    tunInterface: payload.killSwitchTunInterface ?? "utun99",
                    allowedHosts: payload.killSwitchAllowedIPs ?? []
                )
            } else {
                _ = killSwitch.disable(
                    reason: reload ? "reload" : "start"
                )
            }
        } catch {
            // Never leave sing-box running while a requested Kill Switch
            // silently failed to activate.
            _ = supervisor.stop()
            _ = killSwitch.disable(reason: "Kill Switch activation failure")
            throw error
        }

        status.killSwitchActive = killSwitch.isActive
        return status
    }

    private func handleStop() -> DaemonStatus {
        lifecycleOperationLock.lock()
        defer { lifecycleOperationLock.unlock() }

        _ = supervisor.stop()
        _ = killSwitch.disable(reason: "stop")
        return currentStatus()
    }

    private func handleResetKillSwitch() -> DaemonResponse {
        lifecycleOperationLock.lock()
        defer { lifecycleOperationLock.unlock() }

        let cleared = killSwitch.disable(reason: "reset command")
        var status = currentStatus()
        if !cleared, status.killSwitchActive == true {
            return .error(
                code: "kill_switch_reset_failed",
                message: Self.clip(
                    "Failed to clear pf anchor \(KillSwitchManager.anchorName)"
                )
            )
        }
        status.killSwitchActive = false
        return .ok(status)
    }

    private func errorResponse(for error: Error) -> DaemonResponse {
        let code: String
        if let sanitizerError = error as? SanitizerError {
            if case .payloadTooLarge = sanitizerError {
                code = "payload_too_large"
            } else if case .invalidJSON = sanitizerError {
                code = "invalid_configuration"
            } else if case .rootNotObject = sanitizerError {
                code = "invalid_configuration"
            } else {
                code = "config_rejected"
            }
        } else if let supervisorError = error as? ProcessSupervisorError {
            code = supervisorError.errorCode
        } else if let recoveryError = error as? NetworkRecoveryError {
            code = recoveryError.errorCode
        } else if let killSwitchError = error as? KillSwitchError {
            code = killSwitchError.errorCode
        } else if let fileError = error as? FileIOError {
            code = fileError.errorCode
        } else {
            code = "internal_error"
        }

        return .error(
            code: code,
            message: Self.clip(error.localizedDescription)
        )
    }

    private func writeResponse(_ response: DaemonResponse, to fd: Int32) {
        do {
            let frame = try IPCFraming.encode(response)
            try IPCFraming.writeAll(fd: fd, data: frame)
        } catch {
            if case .logs = response,
               let fallback = try? IPCFraming.encode(
                DaemonResponse.error(
                    code: "response_too_large",
                    message: "Log response exceeded IPC frame limit"
                )
               ) {
                try? IPCFraming.writeAll(fd: fd, data: fallback)
            }
        }
    }

    private static func clip(_ message: String, maxCharacters: Int = 2000) -> String {
        let singleLine = message
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        guard singleLine.count > maxCharacters else {
            return singleLine
        }
        return String(singleLine.prefix(maxCharacters)) + "…"
    }

    // MARK: - Signal Shutdown

    private func installSignalHandlers() {
        _ = Darwin.signal(SIGTERM, SIG_IGN)
        _ = Darwin.signal(SIGINT, SIG_IGN)
        _ = Darwin.signal(SIGPIPE, SIG_IGN)

        let terminateSource = DispatchSource.makeSignalSource(
            signal: SIGTERM,
            queue: signalQueue
        )
        terminateSource.setEventHandler { [weak self] in
            self?.shutdownAndExit()
        }

        let interruptSource = DispatchSource.makeSignalSource(
            signal: SIGINT,
            queue: signalQueue
        )
        interruptSource.setEventHandler { [weak self] in
            self?.shutdownAndExit()
        }

        lifecycleLock.lock()
        signalSources = [terminateSource, interruptSource]
        lifecycleLock.unlock()

        terminateSource.resume()
        interruptSource.resume()
    }

    private func shutdownAndExit() {
        lifecycleLock.lock()
        if shuttingDown {
            lifecycleLock.unlock()
            return
        }
        shuttingDown = true
        let fd = listenFD
        listenFD = -1
        let listenerSource = acceptSource
        acceptSource = nil
        let sources = signalSources
        signalSources = []
        lifecycleLock.unlock()

        supervisor.logDaemonMessage("shutdown signal received")

        if let listenerSource {
            if fd >= 0 {
                _ = Darwin.shutdown(fd, SHUT_RDWR)
            }
            listenerSource.cancel()
        } else if fd >= 0 {
            Darwin.close(fd)
        }
        for source in sources {
            source.cancel()
        }

        _ = unlink(socketPath)
        networkRecovery.stopMonitoring()
        lifecycleOperationLock.lock()
        _ = supervisor.stop()
        _ = killSwitch.disable(reason: "daemon shutdown")
        lifecycleOperationLock.unlock()
        exit(EXIT_SUCCESS)
    }
}
