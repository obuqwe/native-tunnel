import AppKit
import CryptoKit
import Foundation
import VPNCore

enum AppUpdateInstallState: Equatable, Sendable {
    case idle
    case downloading(progress: Double, receivedBytes: Int64, totalBytes: Int64)
    case verifying
    case installing
    case relaunching
    case failed(String)

    var isInProgress: Bool {
        switch self {
        case .downloading, .verifying, .installing, .relaunching:
            return true
        case .idle, .failed:
            return false
        }
    }
}

enum AppUpdaterError: Error, Sendable {
    case missingZipAsset
    case notRunningFromAppBundle
    case downloadFailed(String)
    case checksumMismatch
    case extractionFailed(String)
    case invalidBundle(String)
    case signatureVerificationFailed
    case cancelled
    case launchHelperFailed(String)
}

final class AppUpdater: @unchecked Sendable {
    private let lock = NSLock()
    private var activeTask: URLSessionDownloadTask?
    private var activeSession: URLSession?
    private var activeStagingDir: URL?
    private var isCancelledFlag = false

    func cancel() {
        let (task, session, stagingDir) = lock.withLock {
            isCancelledFlag = true
            let result = (activeTask, activeSession, activeStagingDir)
            activeTask = nil
            activeSession = nil
            activeStagingDir = nil
            return result
        }

        task?.cancel()
        session?.invalidateAndCancel()
        if let stagingDir {
            try? FileManager.default.removeItem(at: stagingDir)
        }
    }

    func downloadAndInstall(
        update: AppUpdateInfo,
        onStateChange: @escaping @Sendable (AppUpdateInstallState) -> Void
    ) async throws {
        guard let zipURL = update.zipDownloadURL else {
            throw AppUpdaterError.missingZipAsset
        }

        let currentAppURL = Bundle.main.bundleURL
        guard currentAppURL.pathExtension == "app",
              FileManager.default.fileExists(atPath: currentAppURL.path) else {
            throw AppUpdaterError.notRunningFromAppBundle
        }

        let expectedBundleID = Bundle.main.bundleIdentifier ?? "com.nativevpn.app"

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("native-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: stagingDir,
            withIntermediateDirectories: true
        )

        lock.withLock {
            isCancelledFlag = false
            activeStagingDir = stagingDir
        }

        var handoffCompleted = false
        defer {
            let sessionToInvalidate = lock.withLock {
                activeTask = nil
                let session = activeSession
                activeSession = nil
                activeStagingDir = nil
                return session
            }
            sessionToInvalidate?.invalidateAndCancel()

            if !handoffCompleted {
                try? FileManager.default.removeItem(at: stagingDir)
            }
        }

        onStateChange(.downloading(progress: 0, receivedBytes: 0, totalBytes: 0))

        let zipFileURL = stagingDir.appendingPathComponent(
            update.zipAssetName ?? "Native-update.zip"
        )
        try await downloadFile(from: zipURL, to: zipFileURL) { received, total in
            let progress: Double
            if total > 0 {
                progress = min(max(Double(received) / Double(total), 0), 1)
            } else {
                progress = 0
            }
            onStateChange(
                .downloading(
                    progress: progress,
                    receivedBytes: received,
                    totalBytes: total
                )
            )
        }

        try checkCancelled()
        onStateChange(.verifying)

        if let checksumsURL = update.checksumsURL,
           let zipAssetName = update.zipAssetName {
            try await verifyChecksum(
                fileURL: zipFileURL,
                assetName: zipAssetName,
                checksumsURL: checksumsURL
            )
        }

        try checkCancelled()

        let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(
            at: extractDir,
            withIntermediateDirectories: true
        )
        try runProcess(
            executable: "/usr/bin/ditto",
            arguments: ["-xk", zipFileURL.path, extractDir.path],
            onFailure: { AppUpdaterError.extractionFailed($0) }
        )

        let extractedAppURL = try locateAppBundle(in: extractDir)
        try validateBundle(at: extractedAppURL, expectedBundleID: expectedBundleID)

        // Strip quarantine xattr if present before signature verification & swap.
        _ = try? runProcess(
            executable: "/usr/bin/xattr",
            arguments: ["-dr", "com.apple.quarantine", extractedAppURL.path],
            onFailure: { AppUpdaterError.invalidBundle($0) }
        )

        try runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", extractedAppURL.path],
            onFailure: { _ in AppUpdaterError.signatureVerificationFailed }
        )

        try checkCancelled()
        onStateChange(.installing)

        try launchReplacementHelper(
            currentPID: ProcessInfo.processInfo.processIdentifier,
            targetAppURL: currentAppURL,
            newAppURL: extractedAppURL,
            stagingDir: stagingDir
        )
        handoffCompleted = true

        onStateChange(.relaunching)
        await MainActor.run {
            NSApp.terminate(nil)
            // Fallback in case AppKit defers termination (e.g. sheet dismissal or accessory runloop)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                exit(0)
            }
        }
    }

    // MARK: - Helpers

    private func checkCancelled() throws {
        let cancelled = lock.withLock { isCancelledFlag }
        if cancelled || Task.isCancelled {
            throw AppUpdaterError.cancelled
        }
    }

    private func downloadFile(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let delegate = DownloadDelegate(
                destination: destination,
                onProgress: onProgress,
                onFinish: { result in
                    continuation.resume(with: result)
                }
            )
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 600
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            var request = URLRequest(url: url)
            request.setValue("NativeVPN/\(UpdateChecker.currentAppVersion)", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)

            let cancelled = lock.withLock { () -> Bool in
                if isCancelledFlag {
                    return true
                }
                activeSession = session
                activeTask = task
                return false
            }
            if cancelled {
                session.invalidateAndCancel()
                continuation.resume(throwing: AppUpdaterError.cancelled)
                return
            }

            task.resume()
        }
    }

    private func verifyChecksum(
        fileURL: URL,
        assetName: String,
        checksumsURL: URL
    ) async throws {
        var request = URLRequest(url: checksumsURL)
        request.setValue("NativeVPN/\(UpdateChecker.currentAppVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let content = String(data: data, encoding: .utf8) else {
            throw AppUpdaterError.checksumMismatch
        }

        let expectedHash = parseExpectedSHA256(for: assetName, in: content)
        guard let expectedHash else {
            throw AppUpdaterError.checksumMismatch
        }

        let actualHash = try sha256Hex(of: fileURL)
        guard actualHash.caseInsensitiveCompare(expectedHash) == .orderedSame else {
            throw AppUpdaterError.checksumMismatch
        }
    }

    private func parseExpectedSHA256(for assetName: String, in content: String) -> String? {
        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { continue }
            let hash = String(parts[0])
            var name = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") {
                name.removeFirst()
            }
            if name == assetName && hash.count == 64 {
                return hash
            }
        }
        return nil
    }

    private func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func locateAppBundle(in directory: URL) throws -> URL {
        let preferred = directory.appendingPathComponent("Native.app", isDirectory: true)
        if FileManager.default.fileExists(atPath: preferred.path) {
            return preferred
        }
        let entries = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        if let app = entries.first(where: { $0.pathExtension == "app" }) {
            return app
        }
        throw AppUpdaterError.invalidBundle("Native.app not found in archive")
    }

    private func validateBundle(at appURL: URL, expectedBundleID: String) throws {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data,
                  format: nil
              ) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              bundleID == expectedBundleID else {
            throw AppUpdaterError.invalidBundle("Bundle identifier mismatch")
        }

        let architecture = PackageArchitecture.host
        let paths = ["MacOS/NativeVPNApp", "MacOS/nativevpn-mcp", "Resources/nativevpnd", "Resources/sing-box"]
        for path in paths {
            let file = appURL.appendingPathComponent("Contents/\(path)")
            guard FileManager.default.isExecutableFile(atPath: file.path), architecture.supports(file) else {
                throw AppUpdaterError.invalidBundle("Missing \(architecture.rawValue) executable: \(path)")
            }
        }
    }

    @discardableResult
    private func runProcess(
        executable: String,
        arguments: [String],
        onFailure: (String) -> AppUpdaterError
    ) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            throw onFailure(error.localizedDescription)
        }

        let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: outputData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard process.terminationStatus == 0 else {
            throw onFailure(output.isEmpty ? "exit \(process.terminationStatus)" : output)
        }
        return output
    }

    private func launchReplacementHelper(
        currentPID: Int32,
        targetAppURL: URL,
        newAppURL: URL,
        stagingDir: URL
    ) throws {
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("native-update-apply-\(UUID().uuidString).sh")

        let qTarget = shellQuote(targetAppURL.path)
        let qTargetDir = shellQuote(targetAppURL.deletingLastPathComponent().path)
        let qBackup = shellQuote(targetAppURL.path + ".update-backup")
        let qNewApp = shellQuote(newAppURL.path)
        let qStaging = shellQuote(stagingDir.path)

        let script = """
        #!/bin/sh
        set -u
        PID=\(currentPID)
        TARGET=\(qTarget)
        TARGET_DIR=\(qTargetDir)
        BACKUP=\(qBackup)
        NEW_APP=\(qNewApp)
        STAGING=\(qStaging)

        i=0
        while [ "$i" -lt 40 ]; do
            if ! kill -0 "$PID" 2>/dev/null; then
                break
            fi
            sleep 0.2
            i=$((i + 1))
        done

        if kill -0 "$PID" 2>/dev/null; then
            kill -TERM "$PID" 2>/dev/null || true
            j=0
            while [ "$j" -lt 15 ]; do
                if ! kill -0 "$PID" 2>/dev/null; then
                    break
                fi
                sleep 0.2
                j=$((j + 1))
            done
        fi

        if kill -0 "$PID" 2>/dev/null; then
            kill -KILL "$PID" 2>/dev/null || true
            sleep 0.5
        fi

        swap_direct() {
            rm -rf "$BACKUP"
            if [ -e "$TARGET" ]; then
                mv "$TARGET" "$BACKUP" || return 1
            fi
            if ! mv "$NEW_APP" "$TARGET"; then
                if [ -e "$BACKUP" ]; then
                    mv "$BACKUP" "$TARGET" 2>/dev/null || true
                fi
                return 1
            fi
            rm -rf "$BACKUP"
            /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
            return 0
        }

        if [ -w "$TARGET_DIR" ] && { [ ! -e "$TARGET" ] || [ -w "$TARGET" ]; }; then
            swap_direct
        else
            /usr/bin/osascript - "$TARGET" "$BACKUP" "$NEW_APP" <<'APPLESCRIPT'
        on run argv
            set targetPath to item 1 of argv
            set backupPath to item 2 of argv
            set newAppPath to item 3 of argv
            set cmd to "rm -rf " & quoted form of backupPath & " && mv " & quoted form of targetPath & " " & quoted form of backupPath & " && (mv " & quoted form of newAppPath & " " & quoted form of targetPath & " || (mv " & quoted form of backupPath & " " & quoted form of targetPath & "; exit 1)) && rm -rf " & quoted form of backupPath & " && (/usr/bin/xattr -dr com.apple.quarantine " & quoted form of targetPath & " || true)"
            do shell script cmd with administrator privileges
        end run
        APPLESCRIPT
        fi

        if [ -d "$TARGET" ]; then
            /usr/bin/open "$TARGET" --args --relaunch
        fi

        rm -rf "$STAGING"
        rm -f "$0"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: scriptURL.path
        )

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptURL.path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice

        do {
            try helper.run()
        } catch {
            try? FileManager.default.removeItem(at: scriptURL)
            throw AppUpdaterError.launchHelperFailed(error.localizedDescription)
        }
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let onFinish: @Sendable (Result<Void, Error>) -> Void
    private let lock = NSLock()
    private var finished = false
    private var lastReportTime: TimeInterval = 0

    init(
        destination: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onFinish: @escaping @Sendable (Result<Void, Error>) -> Void
    ) {
        self.destination = destination
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    private func complete(_ result: Result<Void, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        onFinish(result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        let shouldReport = (now - lastReportTime) >= 0.1
            || (totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite)
        if shouldReport {
            lastReportTime = now
        }
        lock.unlock()

        if shouldReport {
            onProgress(totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            complete(.failure(AppUpdaterError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: location, to: destination)
            complete(.success(()))
        } catch {
            complete(.failure(AppUpdaterError.downloadFailed(error.localizedDescription)))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                complete(.failure(AppUpdaterError.cancelled))
            } else {
                complete(.failure(AppUpdaterError.downloadFailed(error.localizedDescription)))
            }
        }
    }
}
