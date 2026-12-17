import Darwin
import Foundation

struct RelatedProcessCandidate: Identifiable, Hashable, Sendable {
    enum Source: String, Sendable {
        case launchAgent
        case launchDaemon
        case privilegedHelper
        case appData
        case runningChild
    }

    let id: String
    let path: String
    let name: String
    let source: Source
    let detail: String
}

struct RelatedProcessesPrompt: Identifiable, Sendable {
    let id: UUID
    let ruleID: UUID
    let appName: String
    let candidates: [RelatedProcessCandidate]

    init(
        id: UUID = UUID(),
        ruleID: UUID,
        appName: String,
        candidates: [RelatedProcessCandidate]
    ) {
        self.id = id
        self.ruleID = ruleID
        self.appName = appName
        self.candidates = candidates
    }
}

enum RelatedProcessScanner {
    static func scan(
        appName: String,
        bundleID: String?,
        bundlePath: String?
    ) async -> [RelatedProcessCandidate] {
        await Task.detached(priority: .userInitiated) {
            scanSynchronously(
                appName: appName,
                bundleID: bundleID,
                bundlePath: bundlePath
            )
        }.value
    }

    // MARK: - Synchronous Scan

    private static func scanSynchronously(
        appName: String,
        bundleID: String?,
        bundlePath: String?
    ) -> [RelatedProcessCandidate] {
        let matcher = makeMatcher(
            appName: appName,
            bundleID: bundleID,
            bundlePath: bundlePath
        )

        var candidates: [RelatedProcessCandidate] = []
        candidates.append(contentsOf: scanLaunchAgentsAndDaemons(matcher: matcher))
        if Task.isCancelled { return [] }

        candidates.append(contentsOf: scanPrivilegedHelpers(matcher: matcher))
        if Task.isCancelled { return [] }

        candidates.append(contentsOf: scanAppData(matcher: matcher))
        if Task.isCancelled { return [] }

        candidates.append(contentsOf: scanRunningChildren(bundlePath: bundlePath))
        return deduplicateAndSort(candidates)
    }

    // MARK: - Matching

    private struct Matcher: Sendable {
        let fullBundleID: String?
        let normalizedBundleID: String?
        let strongTokens: [String]
        let excludedBundlePath: String?

        func matches(_ rawValue: String) -> Bool {
            let lowered = rawValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !lowered.isEmpty else { return false }

            if let fullBundleID,
               containsIdentifier(fullBundleID, in: lowered) {
                return true
            }

            let normalized = normalizedAlphanumeric(rawValue)
            guard !normalized.isEmpty else { return false }

            if let normalizedBundleID,
               normalizedBundleID.count >= 4,
               normalized.contains(normalizedBundleID) {
                return true
            }

            return strongTokens.contains(where: { normalized.contains($0) })
        }

        private func containsIdentifier(
            _ identifier: String,
            in lowered: String
        ) -> Bool {
            guard !identifier.isEmpty,
                  let range = lowered.range(of: identifier) else {
                return false
            }

            if range.lowerBound != lowered.startIndex {
                let previous = lowered[lowered.index(before: range.lowerBound)]
                if previous.isLetter || previous.isNumber {
                    return false
                }
            }

            guard range.upperBound != lowered.endIndex else { return true }
            let next = lowered[range.upperBound]
            return !next.isLetter && !next.isNumber
        }
    }

    private static let genericStrongTokens: Set<String> = [
        "app",
        "apps",
        "helper",
        "helpers",
        "agent",
        "agents",
        "daemon",
        "daemons",
        "service",
        "services",
        "client",
        "clients",
        "desktop",
        "launcher",
        "updater",
        "update",
        "updates",
        "background",
        "system",
        "application",
        "applications",
        "server",
        "manager",
        "monitor",
        "support",
    ]

    private static func makeMatcher(
        appName: String,
        bundleID: String?,
        bundlePath: String?
    ) -> Matcher {
        var strongTokens = Set<String>()
        let cleanBundleID = nonEmpty(bundleID)?.lowercased()
        var fullBundleID: String?
        var normalizedBundleID: String?

        if let cleanBundleID {
            fullBundleID = cleanBundleID
            let normalized = normalizedAlphanumeric(cleanBundleID)
            if normalized.count >= 4 {
                normalizedBundleID = normalized
                strongTokens.insert(normalized)
            }

            let components = cleanBundleID
                .split(separator: ".")
                .map { normalizedAlphanumeric(String($0)) }
                .filter { !$0.isEmpty }

            if let last = components.last,
               last.count >= 4,
               !genericStrongTokens.contains(last) {
                strongTokens.insert(last)
            }
        }

        let appToken = normalizedAlphanumeric(appName)
        if appToken.count >= 4, !genericStrongTokens.contains(appToken) {
            strongTokens.insert(appToken)
        }
        for word in appName
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map(normalizedAlphanumeric) {
            if word.count >= 4, !genericStrongTokens.contains(word) {
                strongTokens.insert(word)
            }
        }

        let excludedBundlePath = canonicalPath(bundlePath)
        if let bundlePath,
           let bundleURL = resolvedURL(bundlePath) {
            let stem = bundleURL.deletingPathExtension().lastPathComponent
            let token = normalizedAlphanumeric(stem)
            if token.count >= 4, !genericStrongTokens.contains(token) {
                strongTokens.insert(token)
            }
        }

        // Reverse-DNS components such as "app" are intentionally not standalone
        // tokens because they would match unrelated files across the system.
        return Matcher(
            fullBundleID: fullBundleID,
            normalizedBundleID: normalizedBundleID,
            strongTokens: strongTokens.sorted(),
            excludedBundlePath: excludedBundlePath
        )
    }

    private static func normalizedAlphanumeric(_ value: String) -> String {
        value.lowercased().unicodeScalars.reduce(into: "") { result, scalar in
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
            }
        }
    }

    // MARK: - LaunchAgents & LaunchDaemons

    private static func scanLaunchAgentsAndDaemons(
        matcher: Matcher
    ) -> [RelatedProcessCandidate] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let locations: [(URL, RelatedProcessCandidate.Source)] = [
            (
                home.appendingPathComponent("Library/LaunchAgents", isDirectory: true),
                .launchAgent
            ),
            (
                URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true),
                .launchAgent
            ),
            (
                URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true),
                .launchDaemon
            ),
        ]

        var results: [RelatedProcessCandidate] = []

        for (directory, source) in locations {
            let entries = directoryEntries(directory, limit: 400)
            for plistURL in entries where plistURL.pathExtension.lowercased() == "plist" {
                if Task.isCancelled { return [] }
                guard let data = try? Data(contentsOf: plistURL),
                      let propertyList = try? PropertyListSerialization.propertyList(
                          from: data,
                          options: [],
                          format: nil
                      ),
                      let plist = propertyList as? [String: Any] else {
                    continue
                }

                let label = nonEmpty(plist["Label"] as? String)
                let associatedBundleIDs = stringValues(
                    plist["AssociatedBundleIdentifiers"]
                )
                let program = nonEmpty(plist["Program"] as? String)
                let arguments = stringValues(plist["ProgramArguments"])
                let firstArgument = nonEmpty(arguments.first)

                var matchFields: [String] = []
                if let label {
                    matchFields.append(label)
                }
                matchFields.append(contentsOf: associatedBundleIDs)
                if let program {
                    matchFields.append(program)
                }
                if let firstArgument {
                    matchFields.append(firstArgument)
                }

                guard let executablePath = resolveLaunchdExecutable(
                    program: program,
                    arguments: arguments
                ) else {
                    continue
                }

                let isMatched = matchFields.contains(where: matcher.matches)
                    || matcher.matches(executablePath)
                guard isMatched,
                      let canonical = canonicalPath(executablePath),
                      isExistingExecutableOrBundle(canonical),
                      !isIgnoredSystemBinary(canonical) else {
                    continue
                }

                let detail = label
                    ?? (plistURL.lastPathComponent as NSString).deletingPathExtension
                if let candidate = makeCandidate(
                    canonicalPath: canonical,
                    source: source,
                    detail: detail,
                    excludedBundlePath: matcher.excludedBundlePath
                ) {
                    results.append(candidate)
                }
            }
        }

        return results
    }

    private static let genericInterpreters: Set<String> = [
        "/bin/sh",
        "/bin/bash",
        "/bin/zsh",
        "/bin/dash",
        "/usr/bin/open",
        "/usr/bin/osascript",
        "/usr/bin/env",
        "/usr/bin/python3",
        "/usr/bin/perl",
        "/usr/bin/ruby",
    ]

    private static func resolveLaunchdExecutable(
        program: String?,
        arguments: [String]
    ) -> String? {
        var rawCandidates: [String] = []
        if let program {
            rawCandidates.append(program)
        }
        if let first = arguments.first {
            rawCandidates.append(first)
        }

        var resolvedCandidates: [String] = []
        for raw in rawCandidates {
            guard let clean = nonEmpty(raw) else { continue }
            let expanded = expandTilde(clean)
            guard expanded.hasPrefix("/") else { continue }
            if genericInterpreters.contains(expanded.lowercased()) {
                if let target = resolveInterpreterTarget(
                    interpreter: expanded,
                    arguments: arguments
                ) {
                    resolvedCandidates.append(target)
                }
            } else if !isIgnoredSystemBinary(expanded) {
                resolvedCandidates.append(expanded)
            }
        }

        for candidate in resolvedCandidates {
            guard let canonical = canonicalPath(candidate) else { continue }
            if isIgnoredSystemBinary(canonical) {
                continue
            }
            if isExistingExecutableOrBundle(canonical) {
                return canonical
            }
        }
        return nil
    }

    private static func resolveInterpreterTarget(
        interpreter: String,
        arguments: [String]
    ) -> String? {
        guard !arguments.isEmpty else { return nil }

        let firstExpanded = expandTilde(arguments[0]).lowercased()
        let startIndex = firstExpanded == interpreter.lowercased() ? 1 : 0
        let interpreterName = URL(fileURLWithPath: interpreter).lastPathComponent.lowercased()

        for rawArgument in arguments.dropFirst(startIndex) {
            guard let argument = nonEmpty(rawArgument) else { continue }
            guard !argument.hasPrefix("-") else { continue }
            if interpreterName == "env",
               !argument.hasPrefix("/"),
               !argument.hasPrefix("~"),
               argument.contains("=") {
                continue
            }
            guard argument.hasPrefix("/") || argument.hasPrefix("~") else { continue }

            let expanded = expandTilde(argument)
            let lowered = expanded.lowercased()
            guard !genericInterpreters.contains(lowered),
                  !isIgnoredSystemBinary(expanded),
                  isExistingExecutableOrBundle(expanded) else {
                continue
            }
            return expanded
        }
        return nil
    }

    // MARK: - Privileged Helper Tools

    private static func scanPrivilegedHelpers(
        matcher: Matcher
    ) -> [RelatedProcessCandidate] {
        let directory = URL(
            fileURLWithPath: "/Library/PrivilegedHelperTools",
            isDirectory: true
        )
        var results: [RelatedProcessCandidate] = []

        for fileURL in directoryEntries(directory, limit: 400) {
            guard matcher.matches(fileURL.lastPathComponent),
                  let canonical = canonicalPath(fileURL.path),
                  isExecutableRegularFile(canonical),
                  !isIgnoredSystemBinary(canonical) else {
                continue
            }

            let detail = fileURL.deletingLastPathComponent().lastPathComponent
            if let candidate = makeCandidate(
                canonicalPath: canonical,
                source: .privilegedHelper,
                detail: detail,
                excludedBundlePath: matcher.excludedBundlePath
            ) {
                results.append(candidate)
            }
        }

        return results
    }

    // MARK: - App Data, Support, Containers & Local Share

    private static let appDataMaxDepth = 3
    private static let appDataEntryLimit = 400

    private static func scanAppData(
        matcher: Matcher
    ) -> [RelatedProcessCandidate] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let roots: [URL] = [
            home.appendingPathComponent("Library/Application Support", isDirectory: true),
            home.appendingPathComponent("Library/Containers", isDirectory: true),
            home.appendingPathComponent("Library/Group Containers", isDirectory: true),
            home.appendingPathComponent(".local/share", isDirectory: true),
        ]

        var results: [RelatedProcessCandidate] = []

        for root in roots {
            for entry in directoryEntries(root, limit: appDataEntryLimit) {
                if Task.isCancelled { return [] }
                guard isDirectory(entry),
                      matcher.matches(entry.lastPathComponent) else {
                    continue
                }

                if entry.pathExtension.lowercased() == "app" {
                    let detail = entry.deletingLastPathComponent().lastPathComponent
                    if let canonical = canonicalPath(entry.path),
                       let candidate = makeCandidate(
                           canonicalPath: canonical,
                           source: .appData,
                           detail: detail,
                           excludedBundlePath: matcher.excludedBundlePath
                       ) {
                        results.append(candidate)
                    }
                    continue
                }

                scanBoundedAppDataDirectory(
                    entry,
                    depth: 0,
                    excludedBundlePath: matcher.excludedBundlePath,
                    results: &results
                )
            }
        }

        return results
    }

    private static func scanBoundedAppDataDirectory(
        _ directory: URL,
        depth: Int,
        excludedBundlePath: String?,
        results: inout [RelatedProcessCandidate]
    ) {
        guard depth < appDataMaxDepth else { return }

        for entry in directoryEntries(directory, limit: appDataEntryLimit) {
            if Task.isCancelled { return }

            let isDirectoryEntry = isDirectory(entry)
            let pathExtension = entry.pathExtension.lowercased()

            if isDirectoryEntry, pathExtension == "app" {
                let detail = entry.deletingLastPathComponent().lastPathComponent
                if let canonical = canonicalPath(entry.path),
                   let candidate = makeCandidate(
                       canonicalPath: canonical,
                       source: .appData,
                       detail: detail,
                       excludedBundlePath: excludedBundlePath
                   ) {
                    results.append(candidate)
                }
                continue
            }

            if isDirectoryEntry {
                if pathExtension == "framework" || isSymbolicLink(entry) {
                    continue
                }
                scanBoundedAppDataDirectory(
                    entry,
                    depth: depth + 1,
                    excludedBundlePath: excludedBundlePath,
                    results: &results
                )
                continue
            }

            guard let canonical = canonicalPath(entry.path),
                  isExecutableFileCandidate(canonical),
                  !isIgnoredSystemBinary(canonical) else {
                continue
            }

            let detail = entry.deletingLastPathComponent().lastPathComponent
            if let candidate = makeCandidate(
                canonicalPath: canonical,
                source: .appData,
                detail: detail,
                excludedBundlePath: excludedBundlePath
            ) {
                results.append(candidate)
            }
        }
    }

    private static func isExecutableFileCandidate(_ path: String) -> Bool {
        let fileManager = FileManager.default
        var isDirectoryValue: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectoryValue),
              !isDirectoryValue.boolValue else {
            return false
        }

        let pathExtension = URL(fileURLWithPath: path).pathExtension.lowercased()
        if pathExtension == "dylib"
            || pathExtension == "so"
            || pathExtension == "framework" {
            return false
        }

        guard fileManager.isExecutableFile(atPath: path),
              let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return false
        }
        defer { try? handle.close() }

        let headerData = handle.readData(ofLength: 64)
        let header = [UInt8](headerData)
        if header.count >= 2, header[0] == 0x23, header[1] == 0x21 {
            return true
        }
        return machOExecutableFileType(handle: handle, header: header) == 2
    }

    private static func machOExecutableFileType(
        handle: FileHandle,
        header: [UInt8]
    ) -> UInt32? {
        guard header.count >= 16 else { return nil }
        let magic = readUInt32BE(header, at: 0)

        switch magic {
        case 0xfeedface, 0xfeedfacf:
            return readUInt32BE(header, at: 12)
        case 0xcefaedfe, 0xcffaedfe:
            return readUInt32LE(header, at: 12)
        case 0xcafebabe, 0xcafebabf, 0xbebafeca, 0xbfbafeca:
            let isBigEndian = magic == 0xcafebabe || magic == 0xcafebabf
            let is64Bit = magic == 0xcafebabf || magic == 0xbfbafeca
            let count = isBigEndian
                ? readUInt32BE(header, at: 4)
                : readUInt32LE(header, at: 4)
            guard count > 0,
                  header.count >= 8 + (is64Bit ? 32 : 20) else {
                return nil
            }

            let offset: UInt64
            if is64Bit {
                offset = isBigEndian
                    ? readUInt64BE(header, at: 8)
                    : readUInt64LE(header, at: 8)
            } else {
                let rawOffset = isBigEndian
                    ? readUInt32BE(header, at: 8)
                    : readUInt32LE(header, at: 8)
                offset = UInt64(rawOffset)
            }

            guard offset > 0, offset < 0x4000_0000 else { return nil }
            guard (try? handle.seek(toOffset: offset)) != nil else { return nil }

            let sliceData = handle.readData(ofLength: 16)
            let slice = [UInt8](sliceData)
            guard slice.count >= 16 else { return nil }

            let sliceMagic = readUInt32BE(slice, at: 0)
            switch sliceMagic {
            case 0xfeedface, 0xfeedfacf:
                return readUInt32BE(slice, at: 12)
            case 0xcefaedfe, 0xcffaedfe:
                return readUInt32LE(slice, at: 12)
            default:
                return nil
            }
        default:
            return nil
        }
    }

    private static func readUInt32BE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readUInt64BE(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= bytes.count else { return 0 }
        var value: UInt64 = 0
        for index in 0..<8 {
            value = (value << 8) | UInt64(bytes[offset + index])
        }
        return value
    }

    private static func readUInt64LE(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= bytes.count else { return 0 }
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(bytes[offset + index]) << UInt64(index * 8)
        }
        return value
    }

    // MARK: - Running Child / Related Processes

    private struct ProcessEntry {
        let pid: Int32
        let ppid: Int32
        let path: String
    }

    private static func scanRunningChildren(
        bundlePath: String?
    ) -> [RelatedProcessCandidate] {
        guard let bundleRoot = canonicalPath(bundlePath) else { return [] }
        let processes = currentProcessTable()
        guard !processes.isEmpty else { return [] }

        var entriesByPID: [Int32: ProcessEntry] = [:]
        var childrenByParentPID: [Int32: [Int32]] = [:]
        var rootPIDs = Set<Int32>()
        var canonicalPathsByPID: [Int32: String] = [:]

        for entry in processes {
            entriesByPID[entry.pid] = entry
            childrenByParentPID[entry.ppid, default: []].append(entry.pid)

            let canonical = canonicalPath(entry.path) ?? entry.path
            canonicalPathsByPID[entry.pid] = canonical
            if isPath(canonical, inside: bundleRoot) {
                rootPIDs.insert(entry.pid)
            }
        }

        guard !rootPIDs.isEmpty else { return [] }

        var visited = rootPIDs
        var queue = Array(rootPIDs)
        var descendantPIDs: [Int32] = []
        var cursor = 0
        while cursor < queue.count {
            let parentPID = queue[cursor]
            cursor += 1
            for childPID in childrenByParentPID[parentPID] ?? [] {
                if visited.insert(childPID).inserted {
                    queue.append(childPID)
                    descendantPIDs.append(childPID)
                }
            }
        }

        var results: [RelatedProcessCandidate] = []
        let bundleName = URL(fileURLWithPath: bundleRoot)
            .deletingPathExtension()
            .lastPathComponent

        for pid in descendantPIDs {
            guard let entry = entriesByPID[pid],
                  let canonical = canonicalPath(canonicalPathsByPID[pid] ?? entry.path),
                  !isPath(canonical, inside: bundleRoot),
                  !isIgnoredSystemBinary(canonical),
                  FileManager.default.fileExists(atPath: canonical) else {
                continue
            }

            let parentEntry = entriesByPID[entry.ppid]
            let parentName = parentEntry.map {
                URL(fileURLWithPath: canonicalPathsByPID[$0.pid] ?? $0.path).lastPathComponent
            } ?? bundleName
            let detail = nonEmpty(parentName) ?? bundleName

            if let candidate = makeCandidate(
                canonicalPath: canonical,
                source: .runningChild,
                detail: detail,
                excludedBundlePath: bundleRoot
            ) {
                results.append(candidate)
            }
        }

        return results
    }

    private static func currentProcessTable() -> [ProcessEntry] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,ppid=,comm="]

        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              let output = String(data: outputData, encoding: .utf8) else {
            return []
        }

        var entries: [ProcessEntry] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = line.split(
                maxSplits: 2,
                whereSeparator: { $0 == " " || $0 == "\t" }
            )
            guard parts.count == 3,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else {
                continue
            }

            let comm = String(parts[2])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let executablePath = processExecutablePath(pid: pid)
                ?? (comm.hasPrefix("/") ? nonEmpty(comm) : nil) else {
                continue
            }

            entries.append(
                ProcessEntry(pid: pid, ppid: ppid, path: executablePath)
            )
        }
        return entries
    }

    private static func processExecutablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = buffer.withUnsafeMutableBytes { rawBuffer in
            proc_pidpath(pid, rawBuffer.baseAddress, UInt32(rawBuffer.count))
        }
        guard length > 0 else { return nil }
        return buffer.withUnsafeBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else { return nil }
            return String(cString: baseAddress)
        }
    }

    // MARK: - Filesystem Helpers

    private static func directoryEntries(_ directory: URL, limit: Int) -> [URL] {
        guard limit > 0 else { return [] }
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isSymbolicLinkKey,
        ]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return Array(contents.prefix(limit))
    }

    private static func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        return values?.isDirectory == true
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
        return values?.isSymbolicLink == true
    }

    private static func isExecutableRegularFile(_ path: String) -> Bool {
        let fileManager = FileManager.default
        var isDirectoryValue: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectoryValue),
              !isDirectoryValue.boolValue else {
            return false
        }
        return fileManager.isExecutableFile(atPath: path)
    }

    private static func isExistingExecutableOrBundle(_ path: String) -> Bool {
        var isDirectoryValue: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: path,
            isDirectory: &isDirectoryValue
        ) else {
            return false
        }
        if isDirectoryValue.boolValue {
            return path.lowercased().hasSuffix(".app")
        }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    private static let ignoredSystemRoots: [String] = [
        "/System",
        "/usr/libexec",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ]

    private static func isIgnoredSystemBinary(_ rawPath: String) -> Bool {
        let path = expandTilde(rawPath).lowercased()
        for root in ignoredSystemRoots {
            if path == root || path.hasPrefix(root + "/") {
                return true
            }
        }
        return false
    }

    private static func isPath(_ rawPath: String, inside rootPath: String) -> Bool {
        let path = rawPath.lowercased()
        let root = rootPath.lowercased()
        return path == root || path.hasPrefix(root + "/")
    }

    private static func canonicalPath(_ rawPath: String?) -> String? {
        guard let clean = nonEmpty(rawPath) else { return nil }
        let expanded = expandTilde(clean)
        var path = URL(fileURLWithPath: expanded)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return path.isEmpty ? nil : path
    }

    private static func resolvedURL(_ rawPath: String) -> URL? {
        guard let clean = nonEmpty(rawPath) else { return nil }
        return URL(fileURLWithPath: expandTilde(clean))
            .resolvingSymlinksInPath()
            .standardizedFileURL
    }

    private static func expandTilde(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func stringValues(_ value: Any?) -> [String] {
        if let string = value as? String {
            return [string]
        }
        if let strings = value as? [String] {
            return strings
        }
        if let items = value as? [Any] {
            return items.compactMap { $0 as? String }
        }
        return []
    }

    // MARK: - Deduplication & Ordering

    private static func makeCandidate(
        canonicalPath pathValue: String,
        source: RelatedProcessCandidate.Source,
        detail: String,
        excludedBundlePath: String?
    ) -> RelatedProcessCandidate? {
        guard let path = canonicalPath(pathValue) else { return nil }
        if let excludedBundlePath, isPath(path, inside: excludedBundlePath) {
            return nil
        }
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard !name.isEmpty else { return nil }
        return RelatedProcessCandidate(
            id: path,
            path: path,
            name: name,
            source: source,
            detail: detail
        )
    }

    private static func deduplicateAndSort(
        _ candidates: [RelatedProcessCandidate]
    ) -> [RelatedProcessCandidate] {
        var byCanonicalPath: [String: RelatedProcessCandidate] = [:]
        for candidate in candidates {
            let key = candidate.id.lowercased()
            if let existing = byCanonicalPath[key] {
                if sourcePriority(candidate.source) < sourcePriority(existing.source) {
                    byCanonicalPath[key] = candidate
                }
            } else {
                byCanonicalPath[key] = candidate
            }
        }

        return byCanonicalPath.values.sorted { lhs, rhs in
            let lhsPriority = sourcePriority(lhs.source)
            let rhsPriority = sourcePriority(rhs.source)
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }
            let nameComparison = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameComparison != .orderedSame {
                return nameComparison == .orderedAscending
            }
            return lhs.path.localizedCaseInsensitiveCompare(rhs.path) == .orderedAscending
        }
    }

    private static func sourcePriority(
        _ source: RelatedProcessCandidate.Source
    ) -> Int {
        switch source {
        case .launchAgent: return 0
        case .launchDaemon: return 1
        case .privilegedHelper: return 2
        case .appData: return 3
        case .runningChild: return 4
        }
    }
}
