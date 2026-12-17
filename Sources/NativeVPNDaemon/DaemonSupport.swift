import Darwin
import Foundation

struct CommandResult: Sendable {
    let exitCode: Int32
    let terminationSignal: Int32?
    let output: String
    let timedOut: Bool
    let spawnError: Int32?

    var succeeded: Bool {
        spawnError == nil && !timedOut && terminationSignal == nil && exitCode == 0
    }

    var diagnosticDescription: String {
        if let spawnError {
            let message = String(cString: strerror(spawnError))
            return "spawn failed (\(spawnError): \(message))"
        }
        if timedOut {
            return "timed out"
        }
        if let terminationSignal {
            return "terminated by signal \(terminationSignal)"
        }
        if exitCode != 0 {
            return "exit code \(exitCode)"
        }
        return "success"
    }
}

enum CommandRunner {
    private static let maxCapturedOutputBytes = 1_048_576

    static func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 10
    ) -> CommandResult {
        runProcess(
            executable: executable,
            arguments: arguments,
            environment: environment,
            timeout: timeout,
            stdinData: nil
        )
    }

    static func run(
        executable: String,
        arguments: [String],
        stdinData: Data,
        environment: [String: String]? = nil,
        timeout: TimeInterval = 10
    ) -> CommandResult {
        runProcess(
            executable: executable,
            arguments: arguments,
            environment: environment,
            timeout: timeout,
            stdinData: stdinData
        )
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        environment: [String: String]?,
        timeout: TimeInterval,
        stdinData: Data?
    ) -> CommandResult {
        func failedSpawn(_ code: Int32) -> CommandResult {
            CommandResult(
                exitCode: -1,
                terminationSignal: nil,
                output: "",
                timedOut: false,
                spawnError: code
            )
        }

        var outputPipeFDs: [Int32] = [-1, -1]
        guard Darwin.pipe(&outputPipeFDs) == 0 else {
            let code = errno
            return failedSpawn(code)
        }

        var readFD = outputPipeFDs[0]
        var writeFD = outputPipeFDs[1]
        normalizePipeDescriptors(readFD: &readFD, writeFD: &writeFD)
        setCloseOnExec(readFD)
        setCloseOnExec(writeFD)

        var inputReadFD: Int32 = -1
        var inputWriteFD: Int32 = -1
        if stdinData != nil {
            var inputPipeFDs: [Int32] = [-1, -1]
            guard Darwin.pipe(&inputPipeFDs) == 0 else {
                let code = errno
                Darwin.close(readFD)
                Darwin.close(writeFD)
                return failedSpawn(code)
            }
            inputReadFD = inputPipeFDs[0]
            inputWriteFD = inputPipeFDs[1]
            normalizePipeDescriptors(
                readFD: &inputReadFD,
                writeFD: &inputWriteFD
            )
            setCloseOnExec(inputReadFD)
            setCloseOnExec(inputWriteFD)
        }

        func closeDescriptors() {
            if readFD >= 0 {
                Darwin.close(readFD)
                readFD = -1
            }
            if writeFD >= 0 {
                Darwin.close(writeFD)
                writeFD = -1
            }
            if inputReadFD >= 0 {
                Darwin.close(inputReadFD)
                inputReadFD = -1
            }
            if inputWriteFD >= 0 {
                Darwin.close(inputWriteFD)
                inputWriteFD = -1
            }
        }

        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            let code = errno
            closeDescriptors()
            return failedSpawn(code)
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        guard posix_spawnattr_init(&attributes) == 0 else {
            let code = errno
            closeDescriptors()
            return failedSpawn(code)
        }
        defer { posix_spawnattr_destroy(&attributes) }

        if stdinData == nil {
            configureFileActions(
                &actions,
                stdinPath: "/dev/null",
                outputFD: writeFD,
                closeReadFD: readFD
            )
        } else {
            configureFileActions(
                &actions,
                stdinFD: inputReadFD,
                outputFD: writeFD,
                closeReadFD: readFD
            )
        }
        configureSpawnAttributes(&attributes)

        let argumentsWithExecutable = [executable] + arguments
        let environmentValues = environment ?? ProcessInfo.processInfo.environment
        let environmentStrings = environmentValues
            .map { "\($0.key)=\($0.value)" }
            .sorted()

        var pid: pid_t = 0
        let spawnStatus = withSpawnStrings(argumentsWithExecutable) { argv in
            withSpawnStrings(environmentStrings) { envp in
                posix_spawn(
                    &pid,
                    executable,
                    &actions,
                    &attributes,
                    argv,
                    envp
                )
            }
        }

        if spawnStatus != 0 {
            closeDescriptors()
            return failedSpawn(spawnStatus)
        }

        Darwin.close(writeFD)
        writeFD = -1
        if inputReadFD >= 0 {
            Darwin.close(inputReadFD)
            inputReadFD = -1
        }

        let flags = fcntl(readFD, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(readFD, F_SETFL, flags | O_NONBLOCK)
        }
        if inputWriteFD >= 0 {
            let inputFlags = fcntl(inputWriteFD, F_GETFL, 0)
            if inputFlags >= 0 {
                _ = fcntl(inputWriteFD, F_SETFL, inputFlags | O_NONBLOCK)
            }
            _ = fcntl(inputWriteFD, F_SETNOSIGPIPE, 1)
        }

        let timeoutNanoseconds = UInt64(max(0, timeout) * 1_000_000_000)
        let deadline = DispatchTime.now().uptimeNanoseconds &+ timeoutNanoseconds

        var captured = Data()
        var childStatus: Int32?
        var timedOut = false
        var pipeClosed = false
        let inputBytes = stdinData ?? Data()
        var inputOffset = 0
        let readBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 8192)
        defer { readBuffer.deallocate() }

        func drainPipe() {
            guard !pipeClosed, readFD >= 0 else { return }
            while true {
                let count = Darwin.read(readFD, readBuffer, 8192)
                if count > 0 {
                    if captured.count < maxCapturedOutputBytes {
                        let remaining = maxCapturedOutputBytes - captured.count
                        captured.append(readBuffer, count: min(count, remaining))
                    }
                    continue
                }
                if count == 0 {
                    pipeClosed = true
                    Darwin.close(readFD)
                    readFD = -1
                    return
                }
                if errno == EINTR {
                    continue
                }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                }
                pipeClosed = true
                Darwin.close(readFD)
                readFD = -1
                return
            }
        }

        func drainInputPipe() {
            guard inputWriteFD >= 0 else { return }
            guard inputOffset < inputBytes.count else {
                Darwin.close(inputWriteFD)
                inputWriteFD = -1
                return
            }

            while inputOffset < inputBytes.count {
                let written = inputBytes.withUnsafeBytes { rawBuffer -> Int in
                    guard let baseAddress = rawBuffer.baseAddress else {
                        return 0
                    }
                    return Darwin.write(
                        inputWriteFD,
                        baseAddress.advanced(by: inputOffset),
                        inputBytes.count - inputOffset
                    )
                }
                if written > 0 {
                    inputOffset += written
                    continue
                }
                if written < 0 {
                    if errno == EINTR {
                        continue
                    }
                    if errno == EAGAIN || errno == EWOULDBLOCK {
                        return
                    }
                }
                Darwin.close(inputWriteFD)
                inputWriteFD = -1
                inputOffset = inputBytes.count
                return
            }

            Darwin.close(inputWriteFD)
            inputWriteFD = -1
        }

        func reapIfExited() {
            guard childStatus == nil, pid > 0 else { return }
            var rawStatus: Int32 = 0
            while true {
                let waited = waitpid(pid, &rawStatus, WNOHANG)
                if waited == pid {
                    childStatus = rawStatus
                    return
                }
                if waited == 0 {
                    return
                }
                if waited < 0 && errno == EINTR {
                    continue
                }
                childStatus = -1
                return
            }
        }

        drainInputPipe()

        while true {
            drainPipe()
            drainInputPipe()
            reapIfExited()

            if childStatus != nil {
                drainPipe()
                break
            }

            let now = DispatchTime.now().uptimeNanoseconds
            if now >= deadline {
                timedOut = true
                if inputWriteFD >= 0 {
                    Darwin.close(inputWriteFD)
                    inputWriteFD = -1
                }
                _ = kill(pid, SIGKILL)
                var rawStatus: Int32 = 0
                while true {
                    let waited = waitpid(pid, &rawStatus, 0)
                    if waited == pid {
                        childStatus = rawStatus
                        break
                    }
                    if waited < 0 && errno == EINTR {
                        continue
                    }
                    childStatus = -1
                    break
                }
                usleep(10_000)
                drainPipe()
                break
            }

            var pollDescriptors: [pollfd] = []
            if !pipeClosed, readFD >= 0 {
                pollDescriptors.append(
                    pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
                )
            }
            if inputWriteFD >= 0 {
                pollDescriptors.append(
                    pollfd(fd: inputWriteFD, events: Int16(POLLOUT), revents: 0)
                )
            }

            if pollDescriptors.isEmpty {
                usleep(5_000)
                continue
            }

            let remainingNanoseconds = deadline - now
            let remainingMilliseconds = Int32(
                min(20, max(1, remainingNanoseconds / 1_000_000))
            )
            _ = pollDescriptors.withUnsafeMutableBufferPointer { buffer in
                Darwin.poll(
                    buffer.baseAddress,
                    nfds_t(buffer.count),
                    remainingMilliseconds
                )
            }
        }

        if readFD >= 0 {
            Darwin.close(readFD)
            readFD = -1
        }
        if inputWriteFD >= 0 {
            Darwin.close(inputWriteFD)
            inputWriteFD = -1
        }
        if childStatus == nil, pid > 0 {
            _ = kill(pid, SIGKILL)
            var rawStatus: Int32 = 0
            while true {
                let waited = waitpid(pid, &rawStatus, 0)
                if waited == pid {
                    childStatus = rawStatus
                    break
                }
                if waited < 0 && errno == EINTR {
                    continue
                }
                break
            }
        }

        let (exitCode, terminationSignal) = decodeWaitStatus(childStatus ?? -1)
        let output = String(decoding: captured, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return CommandResult(
            exitCode: exitCode,
            terminationSignal: terminationSignal,
            output: output,
            timedOut: timedOut,
            spawnError: nil
        )
    }

    static func configureFileActions(
        _ actions: inout posix_spawn_file_actions_t?,
        stdinPath: String,
        outputFD: Int32,
        closeReadFD: Int32?
    ) {
        _ = posix_spawn_file_actions_addopen(
            &actions,
            STDIN_FILENO,
            stdinPath,
            O_RDONLY,
            0
        )
        _ = posix_spawn_file_actions_adddup2(&actions, outputFD, STDOUT_FILENO)
        _ = posix_spawn_file_actions_adddup2(&actions, outputFD, STDERR_FILENO)
        _ = posix_spawn_file_actions_addclose(&actions, outputFD)
        if let closeReadFD, closeReadFD != outputFD {
            _ = posix_spawn_file_actions_addclose(&actions, closeReadFD)
        }
    }

    private static func configureFileActions(
        _ actions: inout posix_spawn_file_actions_t?,
        stdinFD: Int32,
        outputFD: Int32,
        closeReadFD: Int32?
    ) {
        _ = posix_spawn_file_actions_adddup2(
            &actions,
            stdinFD,
            STDIN_FILENO
        )
        _ = posix_spawn_file_actions_addclose(&actions, stdinFD)
        _ = posix_spawn_file_actions_adddup2(&actions, outputFD, STDOUT_FILENO)
        _ = posix_spawn_file_actions_adddup2(&actions, outputFD, STDERR_FILENO)
        _ = posix_spawn_file_actions_addclose(&actions, outputFD)
        if let closeReadFD,
           closeReadFD != outputFD,
           closeReadFD != stdinFD {
            _ = posix_spawn_file_actions_addclose(&actions, closeReadFD)
        }
    }

    static func configureSpawnAttributes(_ attributes: inout posix_spawnattr_t?) {
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)
        var defaultSignals = sigset_t()
        sigfillset(&defaultSignals)

        _ = posix_spawnattr_setsigmask(&attributes, &emptyMask)
        _ = posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
        _ = posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        )
    }

    static func withSpawnStrings<Result>(
        _ strings: [String],
        _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Result
    ) -> Result {
        var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        pointers.append(nil)
        defer {
            for pointer in pointers where pointer != nil {
                free(pointer)
            }
        }
        return pointers.withUnsafeMutableBufferPointer { buffer in
            body(UnsafeMutablePointer(mutating: buffer.baseAddress!))
        }
    }

    static func decodeWaitStatus(_ rawStatus: Int32) -> (exitCode: Int32, signal: Int32?) {
        guard rawStatus >= 0 else {
            return (-1, nil)
        }
        let lowBits = rawStatus & 0x7f
        if lowBits == 0 {
            return ((rawStatus >> 8) & 0xff, nil)
        }
        if lowBits == 0x7f {
            return (-1, nil)
        }
        return (128 + lowBits, lowBits)
    }

    static func normalizePipeDescriptors(readFD: inout Int32, writeFD: inout Int32) {
        if readFD <= STDERR_FILENO {
            let replacement = fcntl(readFD, F_DUPFD_CLOEXEC, Int32(STDERR_FILENO + 1))
            if replacement >= 0 {
                Darwin.close(readFD)
                readFD = replacement
            }
        }
        if writeFD <= STDERR_FILENO {
            let replacement = fcntl(writeFD, F_DUPFD_CLOEXEC, Int32(STDERR_FILENO + 1))
            if replacement >= 0 {
                Darwin.close(writeFD)
                writeFD = replacement
            }
        }
    }

    static func setCloseOnExec(_ fd: Int32) {
        let current = fcntl(fd, F_GETFD, 0)
        if current >= 0 {
            _ = fcntl(fd, F_SETFD, current | FD_CLOEXEC)
        }
    }
}

enum FileIOError: Error, LocalizedError, Sendable {
    case invalidPath(String)
    case directoryOperationFailed(path: String, operation: String, code: Int32)
    case fileIsNotRegular(path: String)
    case fileTooLarge(path: String, limit: Int)
    case tempFileCreationFailed(path: String, code: Int32)
    case writeFailed(path: String, code: Int32)
    case flushFailed(path: String, code: Int32)
    case renameFailed(from: String, to: String, code: Int32)
    case readFailed(path: String, code: Int32)

    var errorDescription: String? {
        switch self {
        case .invalidPath(let path):
            return "Invalid file path: \(path)"
        case .directoryOperationFailed(let path, let operation, let code):
            return "Failed to \(operation) directory \(path): \(code) (\(String(cString: strerror(code))))"
        case .fileIsNotRegular(let path):
            return "Refusing non-regular file at \(path)"
        case .fileTooLarge(let path, let limit):
            return "File \(path) exceeds the \(limit)-byte limit"
        case .tempFileCreationFailed(let path, let code):
            return "Failed to create temporary file \(path): \(code) (\(String(cString: strerror(code))))"
        case .writeFailed(let path, let code):
            return "Failed to write \(path): \(code) (\(String(cString: strerror(code))))"
        case .flushFailed(let path, let code):
            return "Failed to flush \(path): \(code) (\(String(cString: strerror(code))))"
        case .renameFailed(let from, let to, let code):
            return "Failed to rename \(from) to \(to): \(code) (\(String(cString: strerror(code))))"
        case .readFailed(let path, let code):
            return "Failed to read \(path): \(code) (\(String(cString: strerror(code))))"
        }
    }

    var errorCode: String {
        "storage_error"
    }
}

enum SecureFileIO {
    static func ensureDirectory(_ path: String, mode: mode_t) throws {
        guard path.hasPrefix("/"), !path.isEmpty else {
            throw FileIOError.invalidPath(path)
        }

        var info = stat()
        if lstat(path, &info) == 0 {
            guard (info.st_mode & S_IFMT) == S_IFDIR else {
                throw FileIOError.directoryOperationFailed(
                    path: path,
                    operation: "validate",
                    code: ENOTDIR
                )
            }
        } else if errno == ENOENT {
            do {
                try FileManager.default.createDirectory(
                    atPath: path,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: NSNumber(value: mode)]
                )
            } catch {
                let code = (error as NSError).userInfo["NSUnderlyingError"] as? NSError
                let posixCode = Int32(code?.code ?? (error as NSError).code)
                throw FileIOError.directoryOperationFailed(
                    path: path,
                    operation: "create",
                    code: posixCode
                )
            }
        } else {
            throw FileIOError.directoryOperationFailed(
                path: path,
                operation: "inspect",
                code: errno
            )
        }

        guard chmod(path, mode) == 0 else {
            throw FileIOError.directoryOperationFailed(
                path: path,
                operation: "chmod",
                code: errno
            )
        }
    }

    static func fileExists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    static func removeIfExists(_ path: String) throws {
        if unlink(path) == 0 || errno == ENOENT {
            return
        }
        throw FileIOError.directoryOperationFailed(
            path: path,
            operation: "remove",
            code: errno
        )
    }

    static func createTemporaryFile(
        in directory: String,
        prefix: String,
        data: Data,
        mode: mode_t
    ) throws -> String {
        guard directory.hasPrefix("/") else {
            throw FileIOError.invalidPath(directory)
        }

        let safePrefix = prefix
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        let tempPath = directory + "/." + safePrefix + "." + UUID().uuidString + ".tmp"
        let fd = open(
            tempPath,
            O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC,
            mode
        )
        guard fd >= 0 else {
            throw FileIOError.tempFileCreationFailed(path: tempPath, code: errno)
        }

        var shouldDelete = true
        var isOpen = true
        defer {
            if isOpen {
                Darwin.close(fd)
            }
            if shouldDelete {
                _ = unlink(tempPath)
            }
        }

        try writeAll(fd: fd, data: data, path: tempPath)
        if fchmod(fd, mode) != 0 {
            throw FileIOError.writeFailed(path: tempPath, code: errno)
        }
        if fsync(fd) != 0 {
            throw FileIOError.flushFailed(path: tempPath, code: errno)
        }
        if Darwin.close(fd) != 0 {
            let code = errno
            isOpen = false
            throw FileIOError.writeFailed(path: tempPath, code: code)
        }
        isOpen = false

        shouldDelete = false
        return tempPath
    }

    static func writeAtomically(
        _ data: Data,
        to destination: String,
        mode: mode_t
    ) throws {
        let url = URL(fileURLWithPath: destination)
        let directory = url.deletingLastPathComponent().path
        try ensureDirectoryExists(directory, mode: 0o755)
        let tempPath = try createTemporaryFile(
            in: directory,
            prefix: url.lastPathComponent,
            data: data,
            mode: mode
        )
        try atomicReplace(temporaryPath: tempPath, destination: destination)
    }

    static func atomicReplace(
        temporaryPath: String,
        destination: String
    ) throws {
        guard rename(temporaryPath, destination) == 0 else {
            let code = errno
            _ = unlink(temporaryPath)
            throw FileIOError.renameFailed(
                from: temporaryPath,
                to: destination,
                code: code
            )
        }
        fsyncParentDirectory(of: destination)
    }

    static func ensureDirectoryExists(_ path: String, mode: mode_t) throws {
        guard path.hasPrefix("/"), !path.isEmpty else {
            throw FileIOError.invalidPath(path)
        }
        var info = stat()
        if lstat(path, &info) == 0 {
            guard (info.st_mode & S_IFMT) == S_IFDIR else {
                throw FileIOError.directoryOperationFailed(
                    path: path,
                    operation: "validate",
                    code: ENOTDIR
                )
            }
            return
        }
        guard errno == ENOENT else {
            throw FileIOError.directoryOperationFailed(
                path: path,
                operation: "inspect",
                code: errno
            )
        }
        do {
            try FileManager.default.createDirectory(
                atPath: path,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: mode)]
            )
        } catch {
            let code = (error as NSError).userInfo["NSUnderlyingError"] as? NSError
            let posixCode = Int32(code?.code ?? (error as NSError).code)
            throw FileIOError.directoryOperationFailed(
                path: path,
                operation: "create",
                code: posixCode
            )
        }
    }

    static func readRegularFile(path: String, maxBytes: Int) throws -> Data {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            throw FileIOError.readFailed(path: path, code: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            throw FileIOError.fileIsNotRegular(path: path)
        }
        guard info.st_size >= 0, info.st_size <= Int64(maxBytes) else {
            throw FileIOError.fileTooLarge(path: path, limit: maxBytes)
        }

        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            throw FileIOError.readFailed(path: path, code: errno)
        }
        defer { Darwin.close(fd) }

        var openedInfo = stat()
        guard fstat(fd, &openedInfo) == 0 else {
            throw FileIOError.readFailed(path: path, code: errno)
        }
        guard (openedInfo.st_mode & S_IFMT) == S_IFREG else {
            throw FileIOError.fileIsNotRegular(path: path)
        }
        guard openedInfo.st_size >= 0,
              openedInfo.st_size <= Int64(maxBytes) else {
            throw FileIOError.fileTooLarge(path: path, limit: maxBytes)
        }

        var result = Data()
        result.reserveCapacity(Int(openedInfo.st_size))
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { rawBuffer in
                Darwin.read(fd, rawBuffer.baseAddress, rawBuffer.count)
            }
            if count > 0 {
                guard result.count + count <= maxBytes else {
                    throw FileIOError.fileTooLarge(path: path, limit: maxBytes)
                }
                result.append(contentsOf: buffer[0..<count])
            } else if count == 0 {
                return result
            } else if errno == EINTR {
                continue
            } else {
                throw FileIOError.readFailed(path: path, code: errno)
            }
        }
    }

    private static func writeAll(fd: Int32, data: Data, path: String) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var written = 0
            while written < data.count {
                let count = Darwin.write(
                    fd,
                    baseAddress.advanced(by: written),
                    data.count - written
                )
                if count > 0 {
                    written += count
                } else if count < 0 && errno == EINTR {
                    continue
                } else {
                    throw FileIOError.writeFailed(path: path, code: errno)
                }
            }
        }
    }

    private static func fsyncParentDirectory(of path: String) {
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent().path
        let fd = open(directory, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return }
        _ = fsync(fd)
        Darwin.close(fd)
    }
}
