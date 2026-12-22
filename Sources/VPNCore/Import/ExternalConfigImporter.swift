import Foundation
import SQLite3
import Yams

// MARK: - Models

public struct ImportedSubscriptionCandidate: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let url: String
    public let sourceApp: String

    public init(
        id: UUID = UUID(),
        name: String,
        url: String,
        sourceApp: String
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.sourceApp = sourceApp
    }
}

public struct ImportedNodeCandidate: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let node: ServerNode
    public let groupName: String
    public let sourceApp: String

    public init(
        id: UUID = UUID(),
        node: ServerNode,
        groupName: String,
        sourceApp: String
    ) {
        self.id = id
        self.node = node
        self.groupName = groupName
        self.sourceApp = sourceApp
    }
}

public struct ImportedHostRuleCandidate: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let rule: HostRule
    public let sourceApp: String

    public init(
        id: UUID = UUID(),
        rule: HostRule,
        sourceApp: String
    ) {
        self.id = id
        self.rule = rule
        self.sourceApp = sourceApp
    }
}

public struct ImportedAppRuleCandidate: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let rule: AppRule
    public let sourceApp: String

    public init(
        id: UUID = UUID(),
        rule: AppRule,
        sourceApp: String
    ) {
        self.id = id
        self.rule = rule
        self.sourceApp = sourceApp
    }
}

public struct ExternalImportPreview: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceName: String
    public let sourcePath: String
    public let subscriptions: [ImportedSubscriptionCandidate]
    public let nodes: [ImportedNodeCandidate]
    public let hostRules: [ImportedHostRuleCandidate]
    public let appRules: [ImportedAppRuleCandidate]
    public let warnings: [String]

    public init(
        id: UUID = UUID(),
        sourceName: String,
        sourcePath: String,
        subscriptions: [ImportedSubscriptionCandidate] = [],
        nodes: [ImportedNodeCandidate] = [],
        hostRules: [ImportedHostRuleCandidate] = [],
        appRules: [ImportedAppRuleCandidate] = [],
        warnings: [String] = []
    ) {
        self.id = id
        self.sourceName = sourceName
        self.sourcePath = sourcePath
        self.subscriptions = subscriptions
        self.nodes = nodes
        self.hostRules = hostRules
        self.appRules = appRules
        self.warnings = warnings
    }

    public var totalItemsCount: Int {
        subscriptions.count + nodes.count + hostRules.count + appRules.count
    }

    public var isEmpty: Bool {
        totalItemsCount == 0
    }

    public func defaultSelection() -> ExternalImportSelection {
        ExternalImportSelection(
            subscriptionIDs: Set(subscriptions.map(\.id)),
            nodeIDs: Set(nodes.map(\.id)),
            hostRuleIDs: Set(hostRules.map(\.id)),
            appRuleIDs: Set(appRules.map(\.id))
        )
    }
}

public struct ExternalImportSelection: Equatable, Sendable {
    public var subscriptionIDs: Set<UUID>
    public var nodeIDs: Set<UUID>
    public var hostRuleIDs: Set<UUID>
    public var appRuleIDs: Set<UUID>

    public init(
        subscriptionIDs: Set<UUID> = [],
        nodeIDs: Set<UUID> = [],
        hostRuleIDs: Set<UUID> = [],
        appRuleIDs: Set<UUID> = []
    ) {
        self.subscriptionIDs = subscriptionIDs
        self.nodeIDs = nodeIDs
        self.hostRuleIDs = hostRuleIDs
        self.appRuleIDs = appRuleIDs
    }

    public var selectedCount: Int {
        subscriptionIDs.count + nodeIDs.count + hostRuleIDs.count + appRuleIDs.count
    }
}

public struct ExternalImportApplySummary: Equatable, Sendable {
    public let addedSubscriptions: Int
    public let addedNodes: Int
    public let addedHostRules: Int
    public let addedAppRules: Int
    public let skippedDuplicates: Int

    public init(
        addedSubscriptions: Int,
        addedNodes: Int,
        addedHostRules: Int,
        addedAppRules: Int,
        skippedDuplicates: Int
    ) {
        self.addedSubscriptions = addedSubscriptions
        self.addedNodes = addedNodes
        self.addedHostRules = addedHostRules
        self.addedAppRules = addedAppRules
        self.skippedDuplicates = skippedDuplicates
    }

    public var totalAdded: Int {
        addedSubscriptions + addedNodes + addedHostRules + addedAppRules
    }
}

// MARK: - Importer

/// Universal scanner and importer for external macOS VPN / proxy clients
/// (Clash Verge, ClashX, Mihomo Party, FlClash, Hiddify, v2rayN, Nekoray / Throne,
/// sing-box, Shadowrocket / Surge exports, and generic URI / YAML / JSON / WireGuard files).
public enum ExternalConfigImporter {
    private struct KnownClientSpec {
        let name: String
        let relativePaths: [String]
    }

    private static let knownClients: [KnownClientSpec] = [
        KnownClientSpec(
            name: "Shadowrocket",
            relativePaths: [
                "Library/Group Containers/group.com.liguangming.Shadowrocket",
                "Library/Mobile Documents/iCloud~com~liguangming~Shadowrocket/Documents",
            ]
        ),
        KnownClientSpec(
            name: "v2RayTun",
            relativePaths: [
                "Library/Group Containers/2XZUN9L63Z.com.databridges.privacy.v2RayTun",
            ]
        ),
        KnownClientSpec(
            name: "V2Box",
            relativePaths: [
                "Library/Group Containers/group.ac.rage.v2",
            ]
        ),
        KnownClientSpec(
            name: "Clash Verge",
            relativePaths: [
                "Library/Application Support/io.github.clash-verge-rev.clash-verge-rev",
                ".config/clash-verge",
            ]
        ),
        KnownClientSpec(
            name: "ClashX",
            relativePaths: [
                ".config/clash",
                "Library/Application Support/com.west2online.ClashX",
                "Library/Application Support/com.west2online.ClashXMeta",
                "Library/Application Support/com.west2online.ClashXPro",
            ]
        ),
        KnownClientSpec(
            name: "Mihomo Party",
            relativePaths: [
                "Library/Application Support/mihomo-party",
                "Library/Application Support/clash-party",
            ]
        ),
        KnownClientSpec(
            name: "FlClash",
            relativePaths: [
                "Library/Application Support/com.follow.clash",
            ]
        ),
        KnownClientSpec(
            name: "Hiddify",
            relativePaths: [
                "Library/Application Support/Hiddify",
                "Library/Application Support/app.hiddify.com",
                "Library/Containers/app.hiddify.com/Data/Library/Application Support/app.hiddify.com",
            ]
        ),
        KnownClientSpec(
            name: "v2rayN",
            relativePaths: [
                "Library/Application Support/v2rayN",
                ".local/share/v2rayN",
            ]
        ),
        KnownClientSpec(
            name: "Nekoray / Throne",
            relativePaths: [
                ".config/nekoray",
                ".config/Throne",
                "Library/Application Support/nekoray",
                "Library/Application Support/Throne",
            ]
        ),
        KnownClientSpec(
            name: "sing-box",
            relativePaths: [
                "Library/Group Containers/group.io.nekohasekai.sfa",
                "Library/Application Support/sing-box",
                ".config/sing-box",
            ]
        ),
    ]

    private static let allowedExtensions: Set<String> = [
        "yaml", "yml", "json", "conf", "txt", "list", "cfg",
    ]

    private static let ignoredDirectoryNames: Set<String> = [
        "logs", "log", "cache", "caches", "gpucache", "code cache",
        "webstorage", "indexeddb", "local storage", "session storage",
        "crashpad", "blob_storage", "node_modules", ".git", "bin", "geoip", "geosite",
    ]

    private static let maxFileBytes = 5 * 1024 * 1024 // 5 MB
    private static let maxScanDepth = 3
    private static let maxFilesPerSource = 60

    // MARK: Public API

    /// Scans well-known local directories of installed macOS VPN/proxy apps.
    public static func scanInstalledApps(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [ExternalImportPreview] {
        let fm = FileManager.default
        var previews: [ExternalImportPreview] = []

        for client in knownClients {
            var existingDirs: [URL] = []
            for relPath in client.relativePaths {
                let candidate = homeDirectory.appendingPathComponent(relPath)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                    existingDirs.append(candidate)
                }
            }
            guard !existingDirs.isEmpty else { continue }

            var accumulator = PreviewAccumulator(sourceName: client.name)
            for dir in existingDirs {
                scanDirectory(dir, depth: 0, accumulator: &accumulator)
            }

            let preview = accumulator.build(sourcePath: existingDirs[0].path)
            if !preview.isEmpty {
                previews.append(preview)
            }
        }

        return previews
    }

    /// Scans a user-selected file or directory (config file, backup, or client data folder).
    public static func importFromURL(
        _ url: URL,
        sourceName: String? = nil
    ) -> ExternalImportPreview {
        let fm = FileManager.default
        let resolvedName = sourceName
            ?? url.deletingPathExtension().lastPathComponent
        var accumulator = PreviewAccumulator(sourceName: resolvedName.isEmpty ? "Imported" : resolvedName)

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
            if isDir.boolValue {
                scanDirectory(url, depth: 0, accumulator: &accumulator)
            } else {
                scanFile(url, accumulator: &accumulator)
            }
        } else {
            accumulator.warnings.append("Path does not exist: \(url.path)")
        }

        return accumulator.build(sourcePath: url.path)
    }

    /// Parses raw text (YAML, JSON, Surge/Shadowrocket .conf, WireGuard .conf, URI list, or deep links).
    public static func parseContent(
        _ text: String,
        fileName: String = "config",
        sourceName: String = "Imported"
    ) -> ExternalImportPreview {
        var accumulator = PreviewAccumulator(sourceName: sourceName)
        ingestText(text, fileName: fileName, accumulator: &accumulator)
        return accumulator.build(sourcePath: fileName)
    }

    /// Applies selected items from a preview into `NativeVPNConfig` with deduplication.
    @discardableResult
    public static func apply(
        preview: ExternalImportPreview,
        selection: ExternalImportSelection,
        to config: inout NativeVPNConfig
    ) -> ExternalImportApplySummary {
        var addedSubscriptions = 0
        var addedNodes = 0
        var addedHostRules = 0
        var addedAppRules = 0
        var skippedDuplicates = 0

        // 1. Remote subscriptions
        var existingSubURLs = Set(
            config.subscriptions
                .compactMap(\.url)
                .map { normalizeURLKey($0) }
        )
        for sub in preview.subscriptions where selection.subscriptionIDs.contains(sub.id) {
            let key = normalizeURLKey(sub.url)
            guard !key.isEmpty, existingSubURLs.insert(key).inserted else {
                skippedDuplicates += 1
                continue
            }
            let subscription = Subscription(
                name: sub.name.isEmpty ? "Imported" : sub.name,
                url: sub.url,
                enabled: true,
                userAgentPreset: config.settings.globalUserAgentPreset ?? .happ
            )
            config.subscriptions.append(subscription)
            addedSubscriptions += 1
        }

        // 2. Standalone server nodes -> grouped into a manual subscription
        let selectedNodes = preview.nodes.filter { selection.nodeIDs.contains($0.id) }
        if !selectedNodes.isEmpty {
            let groupTitle = "Imported — \(preview.sourceName)"
            let existingKeys = Set(config.subscriptions.flatMap { $0.nodes.map(\.nodeKey) })
            var seenNewKeys = Set<String>()
            var nodesToAdd: [ServerNode] = []

            for candidate in selectedNodes {
                let key = candidate.node.nodeKey
                if existingKeys.contains(key) || !seenNewKeys.insert(key).inserted {
                    skippedDuplicates += 1
                    continue
                }
                nodesToAdd.append(candidate.node)
            }

            if !nodesToAdd.isEmpty {
                if let existingIdx = config.subscriptions.firstIndex(where: {
                    $0.url == nil && $0.name == groupTitle
                }) {
                    config.subscriptions[existingIdx].nodes.append(contentsOf: nodesToAdd)
                    config.subscriptions[existingIdx].lastUpdated = Date()
                } else {
                    let manualSub = Subscription(
                        name: groupTitle,
                        url: nil,
                        enabled: true,
                        autoUpdateIntervalHours: nil,
                        lastUpdated: Date(),
                        nodes: nodesToAdd
                    )
                    config.subscriptions.append(manualSub)
                }
                addedNodes += nodesToAdd.count
            }
        }

        // 3. Host routing rules:
        //    - Disabled existing rules never block importing enabled selected rules.
        //    - Dedup compares full matching semantics (matchKind, value, target), preserving
        //      case sensitivity for regex patterns.
        //    - Contiguous compatible non-ruleSet rules with identical (matchKind, target)
        //      are merged into compact folders in original order, preserving first-match semantics.
        //    - Imported rules are appended without jumping ahead of existing rules.
        struct HostValueKey: Hashable {
            let matchKind: HostMatchKind
            let value: String
            let target: RouteTarget
        }
        var enabledExistingHostValues = Set<HostValueKey>()
        for existing in config.hostRules where existing.enabled {
            for v in existing.values {
                let norm = normalizeHostRuleValue(v, kind: existing.matchKind)
                if !norm.isEmpty {
                    enabledExistingHostValues.insert(
                        HostValueKey(matchKind: existing.matchKind, value: norm, target: existing.target)
                    )
                }
            }
        }

        var appendedHostRules: [HostRule] = []

        func appendCompactHostRule(_ rule: HostRule, values: [String]) {
            guard !values.isEmpty else { return }
            if rule.matchKind != .ruleSet,
               let last = appendedHostRules.last,
               last.matchKind == rule.matchKind,
               last.target == rule.target {
                var merged = last.values
                merged.append(contentsOf: values)
                let targetLabel: String
                switch rule.target {
                case .direct: targetLabel = "Direct"
                case .block: targetLabel = "Block"
                default: targetLabel = "VPN"
                }
                appendedHostRules[appendedHostRules.count - 1] = HostRule(
                    id: last.id,
                    enabled: true,
                    name: "\(preview.sourceName) — \(targetLabel) (\(merged.count))",
                    matchKind: last.matchKind,
                    values: merged,
                    target: last.target
                )
            } else {
                let name = values.count == 1 ? (rule.name.isEmpty ? values[0] : rule.name) : rule.name
                appendedHostRules.append(
                    HostRule(
                        enabled: true,
                        name: name,
                        matchKind: rule.matchKind,
                        values: values,
                        target: rule.target
                    )
                )
                addedHostRules += 1
            }
        }

        for candidate in preview.hostRules where selection.hostRuleIDs.contains(candidate.id) {
            let rule = candidate.rule
            var fresh: [String] = []
            for v in rule.values {
                let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                let norm = normalizeHostRuleValue(clean, kind: rule.matchKind)
                let key = HostValueKey(matchKind: rule.matchKind, value: norm, target: rule.target)
                if enabledExistingHostValues.insert(key).inserted {
                    fresh.append(clean)
                } else {
                    skippedDuplicates += 1
                }
            }
            guard !fresh.isEmpty else { continue }

            if rule.matchKind == .ruleSet {
                for tag in fresh {
                    if let idx = config.ruleSets.firstIndex(where: { $0.tag == tag }) {
                        config.ruleSets[idx].enabled = true
                    }
                }
            }
            appendCompactHostRule(rule, values: fresh)
        }

        config.hostRules.append(contentsOf: appendedHostRules)

        // 4. App / process routing rules
        var enabledAppKeys = Set(
            config.appRules.filter(\.enabled).map { appRuleDedupKey($0) }
        )
        for candidate in preview.appRules where selection.appRuleIDs.contains(candidate.id) {
            let rule = candidate.rule
            let key = appRuleDedupKey(rule)
            if enabledAppKeys.contains(key) {
                skippedDuplicates += 1
                continue
            }
            if let disabledIdx = config.appRules.firstIndex(where: {
                !$0.enabled && appRuleDedupKey($0) == key
            }) {
                config.appRules[disabledIdx].enabled = true
                enabledAppKeys.insert(key)
                addedAppRules += 1
                continue
            }
            enabledAppKeys.insert(key)
            config.appRules.append(rule)
            addedAppRules += 1
        }

        return ExternalImportApplySummary(
            addedSubscriptions: addedSubscriptions,
            addedNodes: addedNodes,
            addedHostRules: addedHostRules,
            addedAppRules: addedAppRules,
            skippedDuplicates: skippedDuplicates
        )
    }

    // MARK: Directory & File Scanning

    private static func scanDirectory(
        _ directory: URL,
        depth: Int,
        accumulator: inout PreviewAccumulator
    ) {
        guard depth <= maxScanDepth, accumulator.scannedFileCount < maxFilesPerSource else {
            return
        }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let sorted = entries.sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
        for entry in sorted {
            guard accumulator.scannedFileCount < maxFilesPerSource else { break }
            let resourceValues = try? entry.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            if resourceValues?.isSymbolicLink == true {
                continue
            }
            if resourceValues?.isDirectory == true {
                let lowerName = entry.lastPathComponent.lowercased()
                if ignoredDirectoryNames.contains(lowerName) {
                    continue
                }
                scanDirectory(entry, depth: depth + 1, accumulator: &accumulator)
            } else {
                let fileName = entry.lastPathComponent
                if fileName == "ServerManager" {
                    guard accumulator.scannedFileCount < maxFilesPerSource else { break }
                    accumulator.scannedFileCount += 1
                    parseShadowrocketServerManager(at: entry, accumulator: &accumulator)
                    continue
                }
                if fileName == "rule.db" {
                    guard accumulator.scannedFileCount < maxFilesPerSource else { break }
                    accumulator.scannedFileCount += 1
                    parseShadowrocketRuleDB(at: entry, accumulator: &accumulator)
                    continue
                }
                let ext = entry.pathExtension.lowercased()
                guard allowedExtensions.contains(ext) else { continue }
                if let size = resourceValues?.fileSize, size > maxFileBytes || size == 0 {
                    continue
                }
                scanFile(entry, accumulator: &accumulator)
            }
        }
    }

    private static func readBoundedFileData(at fileURL: URL) -> Data? {
        if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) {
            if values.isRegularFile == false { return nil }
            if let size = values.fileSize, size <= 0 || size > maxFileBytes {
                return nil
            }
        }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxFileBytes + 1),
              !data.isEmpty,
              data.count <= maxFileBytes else {
            return nil
        }
        return data
    }

    private static func scanFile(_ fileURL: URL, accumulator: inout PreviewAccumulator) {
        guard accumulator.scannedFileCount < maxFilesPerSource else { return }
        let fileName = fileURL.lastPathComponent
        let lowerName = fileName.lowercased()

        // Skip obvious non-config JSON/YAML metadata files
        if lowerName == "package.json" || lowerName == "package-lock.json"
            || lowerName.hasSuffix(".log.json") || lowerName.contains("cache")
        {
            return
        }

        accumulator.scannedFileCount += 1

        if fileName == "ServerManager" {
            parseShadowrocketServerManager(at: fileURL, accumulator: &accumulator)
            return
        }
        if fileName == "rule.db" {
            parseShadowrocketRuleDB(at: fileURL, accumulator: &accumulator)
            return
        }

        guard let data = readBoundedFileData(at: fileURL),
              let text = String(data: data, encoding: .utf8)
        else {
            return
        }

        ingestText(text, fileName: fileName, accumulator: &accumulator)
    }

    // MARK: Universal Content Ingestion

    private static func ingestText(
        _ rawText: String,
        fileName: String,
        accumulator: inout PreviewAccumulator
    ) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // 1. Deep-link URLs (clash://, sing-box://, happ://, v2raytun://)
        extractDeepLinkSubscriptions(from: trimmed, accumulator: &accumulator)

        let ext = (fileName as NSString).pathExtension.lowercased()
        let baseName = (fileName as NSString).deletingPathExtension

        // 2. JSON-based configs (sing-box, Xray, v2rayN, Hiddify, Nekoray, FlClash)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") || ext == "json" {
            if let data = trimmed.data(using: .utf8),
               let jsonObject = try? JSONSerialization.jsonObject(with: data)
            {
                extractFromJSON(jsonObject, fileName: baseName, accumulator: &accumulator)
            }
        }

        // 3. YAML-based configs (Clash / Mihomo profiles.yaml & profile configs)
        if ext == "yaml" || ext == "yml"
            || trimmed.contains("\nproxies:") || trimmed.hasPrefix("proxies:")
            || trimmed.contains("\nrules:") || trimmed.hasPrefix("rules:")
            || trimmed.contains("\nitems:") || trimmed.hasPrefix("items:")
        {
            if let yamlObject = try? Yams.load(yaml: trimmed) {
                extractFromYAML(yamlObject, fileName: baseName, accumulator: &accumulator)
            }
        }

        // 4. Surge / Shadowrocket .conf `[Rule]` section
        if trimmed.contains("[Rule]") {
            extractSectionRules(from: trimmed, accumulator: &accumulator)
        }

        // 5. Server nodes via SubscriptionParser (URI lists, Clash YAML, sing-box JSON, Xray JSON, WireGuard .conf)
        let parsed = SubscriptionParser.parse(rawText: trimmed)
        if !parsed.nodes.isEmpty {
            for node in parsed.nodes {
                accumulator.addNode(node, groupName: baseName.isEmpty ? accumulator.sourceName : baseName)
            }
        } else if trimmed.contains("[Proxy]") {
            accumulator.warnings.append(
                "\(fileName): Surge/Shadowrocket [Proxy] section is not supported for automatic server import"
            )
        }
    }

    // MARK: Shadowrocket Binary Plist & SQLite

    private static func parseShadowrocketServerManager(
        at fileURL: URL,
        accumulator: inout PreviewAccumulator
    ) {
        guard let data = readBoundedFileData(at: fileURL),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [],
                  format: nil
              ),
              let xmlData = try? PropertyListSerialization.data(
                  fromPropertyList: plist,
                  format: .xml,
                  options: 0
              ),
              let xmlRoot = try? PropertyListSerialization.propertyList(
                  from: xmlData,
                  options: [],
                  format: nil
              ) as? [String: Any],
              let objects = xmlRoot["$objects"] as? [Any]
        else {
            return
        }

        func deref(_ raw: Any?) -> Any? {
            guard let dict = raw as? [String: Any],
                  let uid = dict["CF$UID"] as? Int,
                  uid >= 0, uid < objects.count
            else {
                return raw
            }
            let target = objects[uid]
            if let str = target as? String, str == "$null" {
                return nil
            }
            return target
        }

        func str(_ dict: [String: Any], _ key: String) -> String? {
            guard let val = deref(dict[key]) as? String else { return nil }
            let clean = val.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }

        func intVal(_ dict: [String: Any], _ key: String) -> Int? {
            if let i = deref(dict[key]) as? Int { return i }
            if let s = str(dict, key), let i = Int(s) { return i }
            return nil
        }

        func boolVal(_ dict: [String: Any], _ key: String) -> Bool {
            if let b = deref(dict[key]) as? Bool { return b }
            if let i = deref(dict[key]) as? Int { return i != 0 }
            return false
        }

        var dlwServers: [[String: Any]] = []
        for obj in objects {
            guard let dict = obj as? [String: Any],
                  let cls = deref(dict["$class"]) as? [String: Any],
                  (cls["$classname"] as? String) == "DLWServer"
            else {
                continue
            }
            dlwServers.append(dict)
        }

        var hasSubscriptions = false
        for dict in dlwServers {
            guard str(dict, "type")?.lowercased() == "subscribe",
                  let url = str(dict, "host"),
                  isValidSubscriptionURL(url)
            else {
                continue
            }
            let name = str(dict, "title") ?? defaultName(forURL: url)
            accumulator.addSubscription(name: name, url: url)
            hasSubscriptions = true
        }

        for dict in dlwServers {
            guard let rawType = str(dict, "type") else { continue }
            let lowerType = rawType.lowercased()
            if lowerType == "subscribe" { continue }

            // If this node belongs to an imported subscription (`file` is non-empty),
            // skip duplicating it as a standalone node when subscriptions were found.
            if hasSubscriptions, str(dict, "file") != nil {
                continue
            }

            guard let host = str(dict, "host"),
                  let port = intVal(dict, "port"),
                  (1...65535).contains(port)
            else {
                continue
            }

            let proto: ProxyProtocol
            switch lowerType {
            case "vless": proto = .vless
            case "vmess": proto = .vmess
            case "trojan": proto = .trojan
            case "shadowsocks", "ss": proto = .shadowsocks
            case "hysteria2", "hy2": proto = .hysteria2
            case "hysteria": proto = .hysteria
            case "tuic": proto = .tuic
            case "socks5", "socks": proto = .socks
            case "http", "https": proto = .http
            case "wireguard": proto = .wireguard
            default: continue
            }

            let title = str(dict, "title") ?? "\(host):\(port)"
            let credential = str(dict, "password")
            let method = str(dict, "method")
            let sni = str(dict, "peer")
            let pubKey = str(dict, "publicKey")
            let shortId = str(dict, "shortId")
            let tlsEnabled = boolVal(dict, "tls") || pubKey != nil || proto == .hysteria2 || proto == .tuic || proto == .trojan
            let alpnList = str(dict, "alpn")?
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty } ?? []

            let tlsConfig: TLSConfig? = tlsEnabled ? TLSConfig(
                enabled: true,
                serverName: sni,
                insecure: boolVal(dict, "allowInsecure"),
                alpn: alpnList.isEmpty ? nil : alpnList,
                fingerprint: str(dict, "tlsProfile"),
                realityPublicKey: pubKey,
                realityShortID: shortId
            ) : nil

            let transport: TransportConfig? = {
                guard let obfs = str(dict, "obfs")?.lowercased(), obfs != "none" else {
                    return nil
                }
                let param = str(dict, "obfsParam")
                switch obfs {
                case "websocket", "ws":
                    return TransportConfig(
                        type: "ws",
                        path: "/",
                        host: param,
                        headers: param.map { ["Host": $0] }
                    )
                case "grpc":
                    return TransportConfig(type: "grpc", serviceName: param)
                case "http", "h2":
                    return TransportConfig(type: "http", host: param)
                default:
                    return nil
                }
            }()

            let xtlsInt = intVal(dict, "xtls") ?? 0
            let flow: String? = (proto == .vless && xtlsInt > 0) ? "xtls-rprx-vision" : nil

            let node = ServerNode(
                name: title,
                proto: proto,
                server: host,
                port: port,
                uuid: (proto == .vless || proto == .vmess || proto == .tuic) ? credential : nil,
                password: (proto == .shadowsocks || proto == .trojan || proto == .hysteria2 || proto == .hysteria || proto == .socks || proto == .http) ? credential : nil,
                method: proto == .shadowsocks ? method : nil,
                flow: flow,
                tls: tlsConfig,
                transport: transport
            )
            accumulator.addNode(node, groupName: "Shadowrocket")
        }
    }

    private static func parseShadowrocketRuleDB(
        at fileURL: URL,
        accumulator: inout PreviewAccumulator
    ) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(fileURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let db
        else {
            if let db { sqlite3_close(db) }
            return
        }
        defer { sqlite3_close(db) }

        // Determine active rule set name from preferences plist if available
        let prefsURL = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent("Library/Preferences/group.com.liguangming.Shadowrocket.plist")
        var currentRuleName: String?
        if let prefsData = try? Data(contentsOf: prefsURL),
           let prefs = try? PropertyListSerialization.propertyList(from: prefsData, options: [], format: nil) as? [String: Any]
        {
            currentRuleName = prefs["group.com.liguangming.CurrentRuleFileName"] as? String
        }

        // 1. Read geoips from `rule` table
        let geoQuery = currentRuleName != nil
            ? "SELECT value FROM rule WHERE name = ? AND key = 'geoips' LIMIT 1"
            : "SELECT value FROM rule WHERE key = 'geoips' LIMIT 1"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, geoQuery, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            if let ruleName = currentRuleName {
                sqlite3_bind_text(stmt, 1, (ruleName as NSString).utf8String, -1, nil)
            }
            if sqlite3_step(stmt) == SQLITE_ROW,
               let blobPtr = sqlite3_column_blob(stmt, 0)
            {
                let blobSize = Int(sqlite3_column_bytes(stmt, 0))
                let blobData = Data(bytes: blobPtr, count: blobSize)
                for country in extractStringsFromKeyedArchive(blobData) {
                    if let mapped = mapGeoIPTag(country) {
                        accumulator.addHostRule(
                            matchKind: .ruleSet,
                            value: mapped,
                            target: .direct,
                            customName: mapped
                        )
                    }
                }
            }
        }

        // 2. Read non-private IP-CIDR rules from `ipcidr` table and group into a single compact HostRule
        let cidrQuery = "SELECT DISTINCT ipcidr FROM ipcidr LIMIT 200"
        var cidrStmt: OpaquePointer?
        var cidrs: [String] = []
        if sqlite3_prepare_v2(db, cidrQuery, -1, &cidrStmt, nil) == SQLITE_OK, let cidrStmt {
            defer { sqlite3_finalize(cidrStmt) }
            while sqlite3_step(cidrStmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(cidrStmt, 0) {
                    let cidr = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cidr.isEmpty, !isPrivateOrLocalCIDR(cidr) else { continue }
                    cidrs.append(cidr)
                }
            }
        }
        if !cidrs.isEmpty {
            accumulator.addGroupedHostRule(
                name: "Shadowrocket IP-CIDR (\(cidrs.count))",
                matchKind: .ipCIDR,
                values: cidrs,
                target: .direct
            )
        }
    }

    private static func extractStringsFromKeyedArchive(_ data: Data) -> [String] {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let objects = plist["$objects"] as? [Any]
        else {
            return []
        }
        return objects.compactMap { obj in
            guard let s = obj as? String,
                  s != "$null",
                  !s.hasPrefix("NS"),
                  !s.hasPrefix("DLW")
            else {
                return nil
            }
            return s
        }
    }

    private static func isPrivateOrLocalCIDR(_ cidr: String) -> Bool {
        let lower = cidr.lowercased()
        let privatePrefixes = [
            "10.", "127.", "169.254.", "172.16.", "172.17.", "172.18.", "172.19.",
            "172.2", "172.30.", "172.31.", "192.168.", "100.64.", "224.", "0.0.0.0",
            "fc00:", "fd00:", "fe80:", "::1",
        ]
        return privatePrefixes.contains { lower.hasPrefix($0) }
    }

    // MARK: Deep Links

    private static func extractDeepLinkSubscriptions(
        from text: String,
        accumulator: inout PreviewAccumulator
    ) {
        let lines = text.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let lower = line.lowercased()

            if lower.hasPrefix("clash://") || lower.hasPrefix("sing-box://")
                || lower.hasPrefix("v2raytun://") || lower.hasPrefix("happ://")
            {
                guard let comps = URLComponents(string: line) else { continue }
                if let urlParam = comps.queryItems?.first(where: {
                    let k = $0.name.lowercased()
                    return k == "url" || k == "sub" || k == "link"
                })?.value,
                   isValidSubscriptionURL(urlParam)
                {
                    let nameParam = comps.queryItems?.first(where: {
                        $0.name.lowercased() == "name"
                    })?.value
                    let name = nameParam?.isEmpty == false ? nameParam! : defaultName(forURL: urlParam)
                    accumulator.addSubscription(name: name, url: urlParam)
                }
            }
        }
    }

    // MARK: YAML Extraction (Clash Verge / ClashX / Mihomo / FlClash)

    private static func extractFromYAML(
        _ object: Any,
        fileName: String,
        accumulator: inout PreviewAccumulator
    ) {
        guard let dict = object as? [String: Any] else { return }

        // A. Clash Verge / Mihomo Party profiles.yaml (`items: [...]`)
        if let items = dict["items"] as? [[String: Any]] {
            for item in items {
                let type = (item["type"] as? String)?.lowercased() ?? ""
                if type == "remote" || item["url"] is String {
                    if let url = item["url"] as? String, isValidSubscriptionURL(url) {
                        let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        accumulator.addSubscription(
                            name: (name?.isEmpty == false ? name! : defaultName(forURL: url)),
                            url: url
                        )
                    }
                }
            }
        }

        // B. Proxy-providers remote URLs
        if let providers = dict["proxy-providers"] as? [String: Any] {
            for (providerName, rawProvider) in providers {
                if let pDict = rawProvider as? [String: Any],
                   let url = pDict["url"] as? String,
                   isValidSubscriptionURL(url)
                {
                    accumulator.addSubscription(name: providerName, url: url)
                }
            }
        }

        // C. Routing rules (`rules: [...]`)
        if let rawRules = dict["rules"] as? [Any] {
            for entry in rawRules {
                if let line = entry as? String {
                    parseClashRuleLine(line, accumulator: &accumulator)
                }
            }
        }
    }

    // MARK: JSON Extraction (sing-box, Xray, v2rayN, Hiddify, Nekoray, FlClash)

    private static func extractFromJSON(
        _ object: Any,
        fileName: String,
        accumulator: inout PreviewAccumulator
    ) {
        if let array = object as? [Any] {
            for element in array {
                extractFromJSON(element, fileName: fileName, accumulator: &accumulator)
            }
            return
        }

        guard let dict = object as? [String: Any] else { return }

        // A. Subscription metadata objects (v2rayN, Hiddify, FlClash, Nekoray, SFM profiles)
        extractSubscriptionCandidatesFromJSONDict(dict, accumulator: &accumulator)

        // B. sing-box `route.rules`
        if let route = dict["route"] as? [String: Any],
           let rules = route["rules"] as? [[String: Any]]
        {
            for rule in rules {
                parseSingBoxRule(rule, accumulator: &accumulator)
            }
        }

        // C. Xray / v2rayN `routing.rules`
        if let routing = dict["routing"] as? [String: Any],
           let rules = routing["rules"] as? [[String: Any]]
        {
            for rule in rules {
                parseXrayRule(rule, accumulator: &accumulator)
            }
        }

        // D. Nested profile arrays (e.g. `profiles`, `subItem`, `subscriptions`, `groups`)
        for key in ["profiles", "subItem", "subscriptions", "groups", "items"] {
            if let nested = dict[key] as? [Any] {
                for element in nested {
                    if let subDict = element as? [String: Any] {
                        extractSubscriptionCandidatesFromJSONDict(subDict, accumulator: &accumulator)
                    }
                }
            }
        }
    }

    private static func extractSubscriptionCandidatesFromJSONDict(
        _ dict: [String: Any],
        accumulator: inout PreviewAccumulator
    ) {
        let urlKeys = ["url", "subUrl", "subscriptionUrl", "remote_path", "remotePath", "profileUrl"]
        let nameKeys = ["name", "remarks", "remark", "title", "label"]

        for key in urlKeys {
            guard let rawURL = dict[key] as? String, isValidSubscriptionURL(rawURL) else {
                continue
            }
            var foundName: String?
            for nKey in nameKeys {
                if let candidate = dict[nKey] as? String {
                    let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        foundName = clean
                        break
                    }
                }
            }
            accumulator.addSubscription(
                name: foundName ?? defaultName(forURL: rawURL),
                url: rawURL
            )
            break
        }
    }

    // MARK: Rule Parsers

    private static func extractSectionRules(
        from text: String,
        accumulator: inout PreviewAccumulator
    ) {
        var inRuleSection = false
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inRuleSection = (line.lowercased() == "[rule]")
                continue
            }
            if !inRuleSection || line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") || line.hasPrefix(";") {
                continue
            }
            parseClashRuleLine(line, accumulator: &accumulator)
        }
    }

    private static func parseClashRuleLine(
        _ rawLine: String,
        accumulator: inout PreviewAccumulator
    ) {
        let cleaned = rawLine
            .components(separatedBy: " #")[0]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.hasPrefix("#") else { return }

        let parts = cleaned
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count >= 2 else { return }

        let ruleType = parts[0].uppercased()
        if ruleType == "MATCH" || ruleType == "FINAL" {
            return
        }
        guard parts.count >= 3 else { return }

        let value = parts[1]
        let rawTarget = parts[2]
        guard !value.isEmpty, !rawTarget.isEmpty else { return }

        let target = mapExternalTarget(rawTarget)

        switch ruleType {
        case "DOMAIN":
            accumulator.addHostRule(matchKind: .domain, value: value.lowercased(), target: target)
        case "DOMAIN-SUFFIX":
            let normalized = value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if !normalized.isEmpty {
                accumulator.addHostRule(matchKind: .domainSuffix, value: normalized, target: target)
            }
        case "DOMAIN-KEYWORD":
            accumulator.addHostRule(matchKind: .domainKeyword, value: value.lowercased(), target: target)
        case "DOMAIN-REGEX":
            accumulator.addHostRule(matchKind: .domainRegex, value: value, target: target)
        case "IP-CIDR", "IP-CIDR6":
            accumulator.addHostRule(matchKind: .ipCIDR, value: value, target: target)
        case "DST-PORT":
            accumulator.addHostRule(matchKind: .port, value: value, target: target)
        case "GEOSITE":
            if let tag = mapGeositeTag(value) {
                accumulator.addHostRule(matchKind: .ruleSet, value: tag, target: target, customName: tag)
            }
        case "GEOIP":
            if let tag = mapGeoIPTag(value) {
                accumulator.addHostRule(matchKind: .ruleSet, value: tag, target: target, customName: tag)
            }
        case "PROCESS-NAME":
            accumulator.addAppRule(
                displayName: value,
                matchType: .processName(value),
                target: target
            )
        case "PROCESS-PATH":
            let matchType: AppMatchType = value.lowercased().hasSuffix(".app")
                ? .bundlePrefix(value)
                : .exactPath(value)
            let displayName = URL(fileURLWithPath: value)
                .deletingPathExtension()
                .lastPathComponent
            accumulator.addAppRule(
                displayName: displayName.isEmpty ? value : displayName,
                matchType: matchType,
                iconPath: value.lowercased().hasSuffix(".app") ? value : nil,
                target: target
            )
        case "PROCESS-PATH-REGEX":
            if let appPath = extractAppBundleFromRegex(value) {
                let displayName = URL(fileURLWithPath: appPath)
                    .deletingPathExtension()
                    .lastPathComponent
                accumulator.addAppRule(
                    displayName: displayName.isEmpty ? appPath : displayName,
                    matchType: .bundlePrefix(appPath),
                    iconPath: appPath,
                    target: target
                )
            }
        default:
            break
        }
    }

    private static func parseSingBoxRule(
        _ rule: [String: Any],
        accumulator: inout PreviewAccumulator
    ) {
        // Skip internal boilerplate rules
        if let action = (rule["action"] as? String)?.lowercased(),
           action == "sniff" || action == "hijack-dns" || action == "resolve"
        {
            return
        }
        if (rule["ip_is_private"] as? Bool) == true {
            return
        }
        if let proto = rule["protocol"] as? String, proto.lowercased() == "dns" {
            return
        }

        let target: RouteTarget
        if let action = (rule["action"] as? String)?.lowercased(), action == "reject" {
            target = .block
        } else if let outbound = rule["outbound"] as? String {
            target = mapExternalTarget(outbound)
        } else {
            return
        }

        if (rule["invert"] as? Bool) == true {
            accumulator.warnings.append("Skipped inverted sing-box routing rule (not supported)")
            return
        }

        let unsupportedKeys: Set<String> = [
            "port_range", "source_ip_cidr", "source_port", "source_port_range",
            "network", "protocol", "inbound", "ip_is_private", "clash_mode",
            "wifi_ssid", "wifi_bssid", "auth_user", "package_name", "user", "user_id",
        ]
        if rule.keys.contains(where: { unsupportedKeys.contains($0) }) {
            accumulator.warnings.append("Skipped compound sing-box rule with unsupported matcher conditions")
            return
        }

        let procNames = stringList(rule["process_name"])
        let procPaths = stringList(rule["process_path"])
        let procRegexes = stringList(rule["process_path_regex"])
        let hasProcess = !procNames.isEmpty || !procPaths.isEmpty || !procRegexes.isEmpty

        let domains = stringList(rule["domain"])
        let domainSuffixes = stringList(rule["domain_suffix"])
        let domainKeywords = stringList(rule["domain_keyword"])
        let domainRegexes = stringList(rule["domain_regex"])
        let ipCIDRs = stringList(rule["ip_cidr"])
        let ports = portList(rule["port"])
        let ruleSets = stringList(rule["rule_set"])

        if hasProcess {
            // AppRule can represent process + optional domain_suffix conjunction only.
            let hasUnsupportedProcessConjunction = !domains.isEmpty
                || !domainKeywords.isEmpty
                || !domainRegexes.isEmpty
                || !ipCIDRs.isEmpty
                || !ports.isEmpty
                || !ruleSets.isEmpty
            if hasUnsupportedProcessConjunction {
                accumulator.warnings.append(
                    "Skipped compound sing-box process rule combining unsupported matchers"
                )
                return
            }

            for procName in procNames {
                accumulator.addAppRule(
                    displayName: procName,
                    matchType: .processName(procName),
                    target: target,
                    domainSuffixes: domainSuffixes
                )
            }
            for procPath in procPaths {
                let matchType: AppMatchType = procPath.lowercased().hasSuffix(".app")
                    ? .bundlePrefix(procPath)
                    : .exactPath(procPath)
                let displayName = URL(fileURLWithPath: procPath).deletingPathExtension().lastPathComponent
                accumulator.addAppRule(
                    displayName: displayName.isEmpty ? procPath : displayName,
                    matchType: matchType,
                    iconPath: procPath.lowercased().hasSuffix(".app") ? procPath : nil,
                    target: target,
                    domainSuffixes: domainSuffixes
                )
            }
            for procRegex in procRegexes {
                if let appPath = extractAppBundleFromRegex(procRegex) {
                    let displayName = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
                    accumulator.addAppRule(
                        displayName: displayName.isEmpty ? appPath : displayName,
                        matchType: .bundlePrefix(appPath),
                        iconPath: appPath,
                        target: target,
                        domainSuffixes: domainSuffixes
                    )
                }
            }
            return
        }

        // In sing-box, multiple matcher keys in one rule object are ANDed together.
        // Splitting them into independent HostRules would turn AND into OR and widen Direct/Block.
        let activeMatcherDimensions = [
            !domains.isEmpty,
            !domainSuffixes.isEmpty,
            !domainKeywords.isEmpty,
            !domainRegexes.isEmpty,
            !ipCIDRs.isEmpty,
            !ports.isEmpty,
            !ruleSets.isEmpty,
        ].filter { $0 }.count
        if activeMatcherDimensions > 1 {
            accumulator.warnings.append(
                "Skipped compound sing-box rule combining multiple matcher types (AND semantics cannot be split)"
            )
            return
        }

        // Host rules
        for domain in domains {
            accumulator.addHostRule(matchKind: .domain, value: domain.lowercased(), target: target)
        }
        for suffix in domainSuffixes {
            let clean = suffix.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if !clean.isEmpty {
                accumulator.addHostRule(matchKind: .domainSuffix, value: clean, target: target)
            }
        }
        for keyword in domainKeywords {
            accumulator.addHostRule(matchKind: .domainKeyword, value: keyword.lowercased(), target: target)
        }
        for regex in domainRegexes {
            accumulator.addHostRule(matchKind: .domainRegex, value: regex, target: target)
        }
        for cidr in ipCIDRs {
            accumulator.addHostRule(matchKind: .ipCIDR, value: cidr, target: target)
        }
        for port in ports {
            accumulator.addHostRule(matchKind: .port, value: port, target: target)
        }
        for ruleSet in ruleSets {
            if let mapped = mapRuleSetTag(ruleSet) {
                accumulator.addHostRule(matchKind: .ruleSet, value: mapped, target: target, customName: mapped)
            }
        }
    }

    private static func parseXrayRule(
        _ rule: [String: Any],
        accumulator: inout PreviewAccumulator
    ) {
        guard let outboundTag = rule["outboundTag"] as? String else { return }
        let target = mapExternalTarget(outboundTag)

        let unsupportedXrayKeys: Set<String> = [
            "source", "sourcePort", "user", "inboundTag", "protocol", "network", "attrs",
        ]
        if rule.keys.contains(where: { unsupportedXrayKeys.contains($0) }) {
            accumulator.warnings.append("Skipped compound Xray rule with unsupported matcher conditions")
            return
        }

        let domains = stringList(rule["domain"])
        let ips = stringList(rule["ip"])
        let ports = portList(rule["port"])

        // Xray routing rules AND `domain`, `ip`, and `port` together.
        let activeDimensions = [!domains.isEmpty, !ips.isEmpty, !ports.isEmpty].filter { $0 }.count
        if activeDimensions > 1 {
            accumulator.warnings.append(
                "Skipped compound Xray rule combining multiple matcher types (AND semantics cannot be split)"
            )
            return
        }

        for entry in domains {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            if lower.hasPrefix("full:") {
                let val = String(trimmed.dropFirst(5)).lowercased()
                if !val.isEmpty {
                    accumulator.addHostRule(matchKind: .domain, value: val, target: target)
                }
            } else if lower.hasPrefix("domain:") {
                let val = String(trimmed.dropFirst(7)).lowercased()
                if !val.isEmpty {
                    accumulator.addHostRule(matchKind: .domainSuffix, value: val, target: target)
                }
            } else if lower.hasPrefix("regexp:") {
                let val = String(trimmed.dropFirst(7))
                if !val.isEmpty {
                    accumulator.addHostRule(matchKind: .domainRegex, value: val, target: target)
                }
            } else if lower.hasPrefix("geosite:") {
                let tag = String(trimmed.dropFirst(8))
                if let mapped = mapGeositeTag(tag) {
                    accumulator.addHostRule(matchKind: .ruleSet, value: mapped, target: target, customName: mapped)
                }
            } else if !trimmed.isEmpty {
                accumulator.addHostRule(matchKind: .domainKeyword, value: lower, target: target)
            }
        }

        for entry in ips {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            if lower.hasPrefix("geoip:") {
                let tag = String(trimmed.dropFirst(6))
                if let mapped = mapGeoIPTag(tag) {
                    accumulator.addHostRule(matchKind: .ruleSet, value: mapped, target: target, customName: mapped)
                }
            } else if !trimmed.isEmpty {
                accumulator.addHostRule(matchKind: .ipCIDR, value: trimmed, target: target)
            }
        }

        for port in ports {
            accumulator.addHostRule(matchKind: .port, value: port, target: target)
        }
    }

    // MARK: Mapping & Normalization Helpers

    private static func mapExternalTarget(_ raw: String) -> RouteTarget {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "direct"
            || lower == "freedom"
            || lower == "bypass"
            || lower == "direct_ru"
            || lower == "ru_direct"
            || lower == "domestic"
            || lower == "russia" {
            return .direct
        }
        if lower == "reject" || lower == "reject-drop" || lower == "block" || lower == "blackhole" {
            return .block
        }
        return .globalProxy
    }

    private static func mapGeositeTag(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "ru", "category-ru", "geosite-ru":
            return "geosite-ru"
        case "cn", "geosite-cn":
            return "geosite-cn"
        case "ir", "category-ir", "geosite-ir":
            return "geosite-ir"
        case "apple", "geosite-apple":
            return "geosite-apple"
        case "ads", "category-ads", "category-ads-all", "geosite-ads":
            return "geosite-ads"
        case "openai", "geosite-openai", "category-ai-!cn", "ai", "geosite-ai":
            return "geosite-ai"
        case "telegram", "geosite-telegram":
            return "geosite-telegram"
        default:
            return nil
        }
    }

    private static func mapGeoIPTag(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "ru", "geoip-ru":
            return "geoip-ru"
        case "cn", "geoip-cn":
            return "geoip-cn"
        case "ir", "geoip-ir":
            return "geoip-ir"
        default:
            return nil // skip LAN/private (already handled) and unsupported geoip tags
        }
    }

    private static let builtInRoscomVPNTags: Set<String> = Set(
        NativeVPNConfig.defaultRuleSets()
            .map { $0.tag.lowercased() }
            .filter { $0.hasPrefix("roscomvpn-") }
    )

    private static func mapRuleSetTag(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if builtInRoscomVPNTags.contains(lower) {
            return lower
        }
        return mapGeositeTag(raw) ?? mapGeoIPTag(raw)
    }

    private static func extractAppBundleFromRegex(_ pattern: String) -> String? {
        var s = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("^") { s.removeFirst() }
        if s.hasSuffix("/") { s.removeLast() }
        s = s.replacingOccurrences(of: "\\.", with: ".")
        s = s.replacingOccurrences(of: "\\ ", with: " ")
        if s.hasPrefix("/") && s.lowercased().hasSuffix(".app") {
            return s
        }
        return nil
    }

    private static func isValidSubscriptionURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty
        else {
            return false
        }

        // Ignore connectivity test / ruleset / github release / icon URLs
        let ignoredHosts = [
            "www.gstatic.com", "gstatic.com", "cp.cloudflare.com",
            "captive.apple.com", "connectivitycheck.gstatic.com",
            "raw.githubusercontent.com", "github.com",
        ]
        if ignoredHosts.contains(host) {
            return false
        }
        let lowerPath = url.path.lowercased()
        if lowerPath.hasSuffix(".srs") || lowerPath.hasSuffix(".mmdb")
            || lowerPath.hasSuffix(".db") || lowerPath.hasSuffix(".png")
            || lowerPath.hasSuffix(".jpg") || lowerPath.hasSuffix(".svg")
        {
            return false
        }
        return true
    }

    private static func defaultName(forURL raw: String) -> String {
        if let url = URL(string: raw), let host = url.host, !host.isEmpty {
            return host
        }
        return "Subscription"
    }

    private static func stringList(_ value: Any?) -> [String] {
        if let single = value as? String {
            let clean = single.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? [] : [clean]
        }
        if let array = value as? [Any] {
            return array.compactMap { item in
                guard let str = item as? String else { return nil }
                let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? nil : clean
            }
        }
        return []
    }

    private static func portList(_ value: Any?) -> [String] {
        if let intVal = value as? Int {
            return [String(intVal)]
        }
        if let strVal = value as? String {
            return strVal
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        if let array = value as? [Any] {
            return array.compactMap { item in
                if let intVal = item as? Int { return String(intVal) }
                if let strVal = item as? String {
                    let clean = strVal.trimmingCharacters(in: .whitespacesAndNewlines)
                    return clean.isEmpty ? nil : clean
                }
                return nil
            }
        }
        return []
    }

    private static func normalizeURLKey(_ url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed) else {
            return trimmed
        }
        if let scheme = components.scheme {
            components.scheme = scheme.lowercased()
        }
        if let host = components.host {
            components.host = host.lowercased()
        }
        return components.string ?? trimmed
    }

    private static func normalizeHostRuleValue(_ value: String, kind: HostMatchKind) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return kind == .domainRegex ? trimmed : trimmed.lowercased()
    }

    private static func targetDedupKey(_ target: RouteTarget) -> String {
        switch target {
        case .direct:
            return "direct"
        case .block:
            return "block"
        case .globalProxy:
            return "globalProxy"
        case .subscriptionAuto(let id):
            return "subAuto:\(id.uuidString.lowercased())"
        case .subscriptionSelect(let id):
            return "subSelect:\(id.uuidString.lowercased())"
        case .specificServer(let subID, let nodeKey, let fallback):
            return "specific:\(subID.uuidString.lowercased()):\(nodeKey):\(fallback)"
        }
    }

    private static func appRuleDedupKey(_ rule: AppRule) -> String {
        let matchPart: String
        switch rule.matchType {
        case .bundlePrefix(let p): matchPart = "bundle|\(p.lowercased())"
        case .exactPath(let p): matchPart = "path|\(p.lowercased())"
        case .processName(let n): matchPart = "name|\(n.lowercased())"
        case .systemPreset(let preset): matchPart = "preset|\(preset.rawValue)"
        }
        let domainsPart = rule.domainSuffixes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .sorted()
            .joined(separator: ",")
        return "\(matchPart)|domains:\(domainsPart)|target:\(targetDedupKey(rule.target))"
    }

    // MARK: Accumulator

    private struct PreviewAccumulator {
        let sourceName: String
        var scannedFileCount = 0

        private var seenSubURLs = Set<String>()
        private var seenNodeKeys = Set<String>()
        private var seenHostRuleKeys = Set<String>()
        private var seenAppRuleKeys = Set<String>()

        var subscriptions: [ImportedSubscriptionCandidate] = []
        var nodes: [ImportedNodeCandidate] = []
        var hostRules: [ImportedHostRuleCandidate] = []
        var appRules: [ImportedAppRuleCandidate] = []
        var warnings: [String] = []

        init(sourceName: String) {
            self.sourceName = sourceName
        }

        mutating func addSubscription(name: String, url: String) {
            let key = ExternalConfigImporter.normalizeURLKey(url)
            guard seenSubURLs.insert(key).inserted else { return }
            subscriptions.append(
                ImportedSubscriptionCandidate(
                    name: name,
                    url: url.trimmingCharacters(in: .whitespacesAndNewlines),
                    sourceApp: sourceName
                )
            )
        }

        mutating func addNode(_ node: ServerNode, groupName: String) {
            guard seenNodeKeys.insert(node.nodeKey).inserted else { return }
            nodes.append(
                ImportedNodeCandidate(
                    node: node,
                    groupName: groupName,
                    sourceApp: sourceName
                )
            )
        }

        mutating func addHostRule(
            matchKind: HostMatchKind,
            value: String,
            target: RouteTarget,
            customName: String? = nil
        ) {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            let norm = ExternalConfigImporter.normalizeHostRuleValue(clean, kind: matchKind)
            let key = "\(matchKind.rawValue)|\(norm)|\(ExternalConfigImporter.targetDedupKey(target))"
            guard seenHostRuleKeys.insert(key).inserted else { return }
            let rule = HostRule(
                enabled: true,
                name: customName ?? clean,
                matchKind: matchKind,
                values: [clean],
                target: target
            )
            hostRules.append(
                ImportedHostRuleCandidate(rule: rule, sourceApp: sourceName)
            )
        }

        mutating func addGroupedHostRule(
            name: String,
            matchKind: HostMatchKind,
            values: [String],
            target: RouteTarget
        ) {
            let cleaned = Array(Set(values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
            guard !cleaned.isEmpty else { return }
            let normVals = cleaned
                .map { ExternalConfigImporter.normalizeHostRuleValue($0, kind: matchKind) }
                .joined(separator: ",")
            let key = "\(matchKind.rawValue)|\(normVals)|\(ExternalConfigImporter.targetDedupKey(target))"
            guard seenHostRuleKeys.insert(key).inserted else { return }
            let rule = HostRule(
                enabled: true,
                name: name,
                matchKind: matchKind,
                values: cleaned,
                target: target
            )
            hostRules.append(
                ImportedHostRuleCandidate(rule: rule, sourceApp: sourceName)
            )
        }

        mutating func addAppRule(
            displayName: String,
            matchType: AppMatchType,
            iconPath: String? = nil,
            target: RouteTarget,
            domainSuffixes: [String] = []
        ) {
            let rule = AppRule(
                enabled: true,
                displayName: displayName,
                iconPath: iconPath,
                matchType: matchType,
                target: target,
                domainSuffixes: domainSuffixes
            )
            let key = ExternalConfigImporter.appRuleDedupKey(rule)
            guard seenAppRuleKeys.insert(key).inserted else { return }
            appRules.append(
                ImportedAppRuleCandidate(rule: rule, sourceApp: sourceName)
            )
        }

        func build(sourcePath: String) -> ExternalImportPreview {
            ExternalImportPreview(
                sourceName: sourceName,
                sourcePath: sourcePath,
                subscriptions: subscriptions,
                nodes: nodes,
                hostRules: hostRules,
                appRules: appRules,
                warnings: warnings
            )
        }
    }
}
