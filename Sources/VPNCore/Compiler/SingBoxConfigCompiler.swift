import CryptoKit
import Foundation

public struct CompiledSingBoxConfig: Equatable, Sendable {
    public let jsonData: Data
    public let outboundTagsByNodeKey: [String: String]
    public let subscriptionAutoTags: [UUID: String]
    public let subscriptionSelectTags: [UUID: String]
    public let warnings: [String]
    public let emittedOutboundTags: Set<String>
    public let globalProxyMembers: Set<String>
    public let subscriptionSelectMembers: [String: Set<String>]

    public init(
        jsonData: Data,
        outboundTagsByNodeKey: [String: String],
        subscriptionAutoTags: [UUID: String],
        subscriptionSelectTags: [UUID: String],
        warnings: [String],
        emittedOutboundTags: Set<String> = [],
        globalProxyMembers: Set<String> = [],
        subscriptionSelectMembers: [String: Set<String>] = [:]
    ) {
        self.jsonData = jsonData
        self.outboundTagsByNodeKey = outboundTagsByNodeKey
        self.subscriptionAutoTags = subscriptionAutoTags
        self.subscriptionSelectTags = subscriptionSelectTags
        self.warnings = warnings
        self.emittedOutboundTags = emittedOutboundTags
        self.globalProxyMembers = globalProxyMembers
        self.subscriptionSelectMembers = subscriptionSelectMembers
    }
}

public enum SingBoxConfigCompilerError: Error, LocalizedError, Equatable, Sendable {
    case invalidPort(name: String, value: Int)
    case serializationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPort(let name, let value):
            return "Invalid \(name) port: \(value) (expected 1...65535)"
        case .serializationFailed(let message):
            return "Failed to serialize sing-box configuration: \(message)"
        }
    }
}

/// Compiles the persisted NativeVPN configuration into a strict sing-box-lx 1.14 JSON document.
public struct SingBoxConfigCompiler: Sendable {
    static func temporaryDirectRule(_ app: AppRule) throws -> [String: Any] {
        guard case .exactPath(let path) = app.matchType, app.target == .direct,
              app.enabled, !app.domainSuffixes.isEmpty else { throw CocoaError(.coderInvalidValue) }
        return compoundRule(matcher: ["process_path": [path]], suffixes: app.domainSuffixes,
                            target: ["outbound": "direct"])
    }

    fileprivate static func compoundRule(matcher: [String: Any], suffixes: [String], target: [String: Any]) -> [String: Any] {
        var result = matcher
        result["domain_suffix"] = suffixes
        result.merge(target) { _, value in value }
        return result
    }

    public init() {}

    public static func cachedRemoteRuleSetFileName(
        tag: String,
        remoteURL: String
    ) -> String? {
        let cleanTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTag.isEmpty, !cleanURL.isEmpty else {
            return nil
        }

        let sanitizedTag = cleanTag
            .replacingOccurrences(
                of: #"[^A-Za-z0-9_-]+"#,
                with: "-",
                options: .regularExpression
            )
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        let prefix = String((sanitizedTag.isEmpty ? "ruleset" : sanitizedTag).prefix(64))
        let digest = SHA256.hash(data: Data(cleanURL.utf8))
        let shortHash = digest.prefix(4)
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(prefix)-\(shortHash).srs"
    }

    public func compile(
        config: NativeVPNConfig,
        clashAPISecret: String,
        cacheFilePath: String,
        ruleSetsDirectory: String,
        skipUncachedRemoteRuleSets: Bool = false
    ) throws -> CompiledSingBoxConfig {
        try Self.compile(
            config: config,
            clashAPISecret: clashAPISecret,
            cacheFilePath: cacheFilePath,
            ruleSetsDirectory: ruleSetsDirectory,
            skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets
        )
    }

    public static func compile(
        config: NativeVPNConfig,
        clashAPISecret: String,
        cacheFilePath: String,
        ruleSetsDirectory: String,
        skipUncachedRemoteRuleSets: Bool = false
    ) throws -> CompiledSingBoxConfig {
        try CompilerEngine.compile(
            config: config,
            clashAPISecret: clashAPISecret,
            cacheFilePath: cacheFilePath,
            ruleSetsDirectory: ruleSetsDirectory,
            skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets
        )
    }
}

// MARK: - Compiler Engine

private enum CompilerEngine {
    static func compile(
        config: NativeVPNConfig,
        clashAPISecret: String,
        cacheFilePath: String,
        ruleSetsDirectory: String,
        skipUncachedRemoteRuleSets: Bool = false
    ) throws -> CompiledSingBoxConfig {
        let state = State(
            config: config,
            clashAPISecret: clashAPISecret,
            cacheFilePath: cacheFilePath,
            ruleSetsDirectory: ruleSetsDirectory,
            skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets
        )
        return try state.run()
    }

    private struct NodeLocation {
        let subscriptionID: UUID
        let subscriptionName: String
        let index: Int
        let node: ServerNode

        var identityKey: String {
            "\(subscriptionID.uuidString.lowercased())|\(node.nodeKey)"
        }
    }

    private struct SpecificNodeRequest: Hashable {
        let subscriptionID: UUID
        let nodeKey: String
        let fallbackToSubAuto: Bool
    }

    private enum NodeKind {
        case outbound
        case endpoint
    }

    private enum TargetResolution {
        case outbound(String)
        case reject
    }

    private struct ParsedDNSServer {
        let type: String
        let server: String?
        let port: Int?
        let path: String?
        let tlsServerName: String?
    }

    private final class State {
        let config: NativeVPNConfig
        let clashAPISecret: String
        let cacheFilePath: String
        let ruleSetsDirectory: String
        let skipUncachedRemoteRuleSets: Bool

        let enabledSubscriptions: [Subscription]
        let enabledSubscriptionByID: [UUID: Subscription]
        let allSubscriptionsByID: [UUID: Subscription]
        let locationsBySubscription: [UUID: [NodeLocation]]
        let locationsByNodeKey: [String: [NodeLocation]]
        let enabledRuleSets: [String: RuleSetDefinition]

        var warnings: [String] = []

        var effectiveFakeIP: Bool {
            config.settings.dns.enableFakeIP && config.settings.tunnelMode == .tun
        }

        var referencedSubscriptionIDs: Set<UUID> = []
        var allNodesRequested: Set<UUID> = []
        var autoRequested: Set<UUID> = []
        var specificRequests: [SpecificNodeRequest] = []
        var specificRequestSet: Set<SpecificNodeRequest> = []
        var fallbackSubscriptionID: UUID?

        var outbounds: [[String: Any]] = []
        var endpoints: [[String: Any]] = []
        var emittedTagsByIdentity: [String: String] = [:]
        var visitingIdentities: Set<String> = []
        var outboundTagsByNodeKey: [String: String] = [:]

        var subscriptionNodeTags: [UUID: [String]] = [:]
        var selectableNodeTags: [UUID: [String]] = [:]
        var specificTags: [SpecificNodeRequest: String] = [:]

        var autoTags: [UUID: String] = [:]
        var selectTags: [UUID: String] = [:]
        var subscriptionSelectMembers: [String: Set<String>] = [:]
        var autoGroupDictionaries: [[String: Any]] = []
        var selectGroupDictionaries: [[String: Any]] = []

        var usedRuleSets: Set<String> = []
        var resolutionWarningKeys: Set<String> = []
        var needsBlockOutbound = false

        init(
            config: NativeVPNConfig,
            clashAPISecret: String,
            cacheFilePath: String,
            ruleSetsDirectory: String,
            skipUncachedRemoteRuleSets: Bool = false
        ) {
            self.config = config
            self.clashAPISecret = clashAPISecret
            self.cacheFilePath = cacheFilePath
            self.ruleSetsDirectory = ruleSetsDirectory
            self.skipUncachedRemoteRuleSets = skipUncachedRemoteRuleSets

            var initialWarnings: [String] = []

            let subscriptions = config.subscriptions.filter(\.enabled)
            self.enabledSubscriptions = subscriptions

            var enabledByID: [UUID: Subscription] = [:]
            var allByID: [UUID: Subscription] = [:]
            for subscription in config.subscriptions {
                if allByID[subscription.id] == nil {
                    allByID[subscription.id] = subscription
                } else {
                    initialWarnings.append("Duplicate subscription ID \(subscription.id.uuidString); keeping the first occurrence")
                }
                if subscription.enabled, enabledByID[subscription.id] == nil {
                    enabledByID[subscription.id] = subscription
                }
            }
            self.enabledSubscriptionByID = enabledByID
            self.allSubscriptionsByID = allByID

            var bySubscription: [UUID: [NodeLocation]] = [:]
            var byNodeKey: [String: [NodeLocation]] = [:]
            for subscription in subscriptions {
                var seenNodeKeys: Set<String> = []
                var locations: [NodeLocation] = []
                for (index, originalNode) in subscription.nodes.enumerated() {
                    var node = originalNode
                    if Self.nonEmpty(node.nodeKey) == nil {
                        node.nodeKey = ServerNode.makeNodeKey(
                            proto: node.proto,
                            server: node.server,
                            port: node.port,
                            strippedName: node.strippedName
                        )
                    }
                    guard seenNodeKeys.insert(node.nodeKey).inserted else {
                        initialWarnings.append(
                            "Subscription '\(subscription.name)' contains duplicate nodeKey '\(node.nodeKey)'; keeping the first occurrence"
                        )
                        continue
                    }
                    let location = NodeLocation(
                        subscriptionID: subscription.id,
                        subscriptionName: subscription.name,
                        index: index,
                        node: node
                    )
                    locations.append(location)
                    byNodeKey[node.nodeKey, default: []].append(location)
                }
                bySubscription[subscription.id] = locations
            }
            self.locationsBySubscription = bySubscription
            self.locationsByNodeKey = byNodeKey

            var ruleSets: [String: RuleSetDefinition] = [:]
            for definition in config.ruleSets where definition.enabled {
                guard let tag = Self.nonEmpty(definition.tag) else {
                    initialWarnings.append("Ignoring enabled rule set with empty tag")
                    continue
                }
                if ruleSets[tag] == nil {
                    ruleSets[tag] = definition
                } else {
                    initialWarnings.append("Duplicate enabled rule set tag '\(tag)'; keeping the first occurrence")
                }
            }
            self.enabledRuleSets = ruleSets
            self.warnings.append(contentsOf: initialWarnings)
        }

        // MARK: Run

        func run() throws -> CompiledSingBoxConfig {
            let settings = config.settings
            guard (1...65535).contains(settings.mixedProxyPort) else {
                throw SingBoxConfigCompilerError.invalidPort(
                    name: "mixedProxyPort",
                    value: settings.mixedProxyPort
                )
            }
            guard (1...65535).contains(settings.clashAPIPort) else {
                throw SingBoxConfigCompilerError.invalidPort(
                    name: "clashAPIPort",
                    value: settings.clashAPIPort
                )
            }

            registerReferences()
            emitReferencedNodes()
            buildSubscriptionGroups()

            let (globalProxy, vpnOutbound) = buildGlobalAndVPNSelectors()
            // Any active proxy node or fail-closed block state requires DNS and
            // remote rule-sets to route exclusively through the VPN-only selector.
            let proxyAvailable = hasAnyProxyNode || needsBlockOutbound

            let routeRules = buildRouteRules()
            let dnsDictionary = buildDNSDictionary(hasAnyProxy: proxyAvailable)
            let ruleSetDictionaries = buildRuleSetDictionaries(hasAnyProxy: proxyAvailable)
            let routeDictionary = buildRouteDictionary(
                rules: routeRules,
                ruleSets: ruleSetDictionaries
            )

            var allOutbounds = outbounds
            allOutbounds.append(contentsOf: autoGroupDictionaries)
            allOutbounds.append(contentsOf: selectGroupDictionaries)
            allOutbounds.append(globalProxy)
            if let vpnOutbound {
                allOutbounds.append(vpnOutbound)
            }
            allOutbounds.append(["type": "direct", "tag": "direct", "domain_resolver": "dns-direct"])
            if needsBlockOutbound {
                allOutbounds.append(["type": "block", "tag": "block"])
            }

            let services: [[String: Any]] = []
            let experimental = buildExperimentalDictionary()
            let log: [String: Any] = [
                "level": "warn",
                "timestamp": true,
            ]

            var root: [String: Any] = [
                "log": log,
                "dns": dnsDictionary,
                "endpoints": endpoints,
                "inbounds": buildInbounds(),
                "outbounds": allOutbounds,
                "route": routeDictionary,
                "services": services,
                "experimental": experimental,
            ]
            if !endpoints.isEmpty {
                root["lx"] = [
                    "wg": [
                        "idle": [
                            "suspend": "30s",
                            "suspend_reachable": "5m",
                            "teardown": "10m",
                            "lazy_build": true,
                            "build_max": 4,
                            "build_overflow": "wait",
                        ],
                        "buffers": [
                            "read_datagram_count": 16,
                            "send_by_mtu": true,
                        ],
                    ],
                ]
            }

            guard JSONSerialization.isValidJSONObject(root) else {
                throw SingBoxConfigCompilerError.serializationFailed("Root object contains non-JSON values")
            }

            var emittedOutboundTags = Set<String>()
            for item in allOutbounds {
                if let tag = item["tag"] as? String {
                    emittedOutboundTags.insert(tag)
                }
            }
            for item in endpoints {
                if let tag = item["tag"] as? String {
                    emittedOutboundTags.insert(tag)
                }
            }
            let globalProxyMembers = Set(
                (globalProxy["outbounds"] as? [String]) ?? []
            )

            let jsonData: Data
            do {
                jsonData = try JSONSerialization.data(
                    withJSONObject: root,
                    options: [.sortedKeys, .withoutEscapingSlashes]
                )
            } catch {
                throw SingBoxConfigCompilerError.serializationFailed(error.localizedDescription)
            }

            return CompiledSingBoxConfig(
                jsonData: jsonData,
                outboundTagsByNodeKey: outboundTagsByNodeKey,
                subscriptionAutoTags: autoTags,
                subscriptionSelectTags: selectTags,
                warnings: warnings,
                emittedOutboundTags: emittedOutboundTags,
                globalProxyMembers: globalProxyMembers,
                subscriptionSelectMembers: subscriptionSelectMembers
            )
        }

        // MARK: Reference Collection

        private func registerReferences() {
            registerTarget(config.activeGlobalTarget, source: "activeGlobalTarget")

            for appRule in config.appRules where appRule.enabled {
                registerTarget(appRule.target, source: "app rule '\(appRule.displayName)'")
            }

            if config.settings.routingMode != .appOnly {
                for hostRule in config.hostRules where hostRule.enabled {
                    registerTarget(hostRule.target, source: "host rule '\(hostRule.name)'")
                }
                for ruleSet in config.ruleSets where ruleSet.enabled {
                    registerTarget(ruleSet.effectiveTarget, source: "rule set '\(ruleSet.tag)'")
                }
            }

            if !isSubscriptionTarget(config.activeGlobalTarget) {
                let referencedIDs = referencedSubscriptionIDs
                let selectedByKey = enabledSubscriptions.first { subscription in
                    guard let selectedKey = trimmed(subscription.selectedNodeKey) else {
                        return false
                    }
                    return locationsBySubscription[subscription.id]?.contains {
                        $0.node.nodeKey == selectedKey
                    } == true
                }
                let firstReferencedWithNodes = enabledSubscriptions.first { subscription in
                    referencedIDs.contains(subscription.id)
                        && !(locationsBySubscription[subscription.id]?.isEmpty ?? true)
                }
                let firstWithNodes = enabledSubscriptions.first {
                    !(locationsBySubscription[$0.id]?.isEmpty ?? true)
                }

                let chosen: Subscription?
                if case .globalProxy = config.activeGlobalTarget {
                    chosen = selectedByKey ?? firstReferencedWithNodes ?? firstWithNodes
                } else {
                    chosen = firstReferencedWithNodes ?? selectedByKey ?? firstWithNodes
                }

                if let chosen {
                    fallbackSubscriptionID = chosen.id
                    allNodesRequested.insert(chosen.id)
                }
            }
        }

        private func registerTarget(_ target: RouteTarget, source: String) {
            switch target {
            case .direct, .block, .globalProxy:
                return
            case .subscriptionAuto(let subscriptionID):
                noteSubscriptionReference(subscriptionID, source: source)
                referencedSubscriptionIDs.insert(subscriptionID)
                allNodesRequested.insert(subscriptionID)
                autoRequested.insert(subscriptionID)
            case .subscriptionSelect(let subscriptionID):
                noteSubscriptionReference(subscriptionID, source: source)
                referencedSubscriptionIDs.insert(subscriptionID)
                allNodesRequested.insert(subscriptionID)
            case .specificServer(let subscriptionID, let nodeKey, let fallbackToSubAuto):
                noteSubscriptionReference(subscriptionID, source: source)
                referencedSubscriptionIDs.insert(subscriptionID)
                let request = SpecificNodeRequest(
                    subscriptionID: subscriptionID,
                    nodeKey: nodeKey,
                    fallbackToSubAuto: fallbackToSubAuto
                )
                if specificRequestSet.insert(request).inserted {
                    specificRequests.append(request)
                }
                if fallbackToSubAuto {
                    allNodesRequested.insert(subscriptionID)
                    autoRequested.insert(subscriptionID)
                }
            }
        }

        private func noteSubscriptionReference(_ subscriptionID: UUID, source: String) {
            if enabledSubscriptionByID[subscriptionID] != nil {
                return
            }
            if let subscription = allSubscriptionsByID[subscriptionID] {
                warnings.append(
                    "\(source) references disabled subscription '\(subscription.name)' (\(subscriptionID.uuidString)); it will not be compiled"
                )
            } else {
                warnings.append(
                    "\(source) references missing subscription \(subscriptionID.uuidString); it will not be compiled"
                )
            }
        }

        private func isSubscriptionTarget(_ target: RouteTarget) -> Bool {
            switch target {
            case .subscriptionAuto, .subscriptionSelect, .specificServer:
                return true
            case .direct, .block, .globalProxy:
                return false
            }
        }

        // MARK: Node Emission

        private func emitReferencedNodes() {
            for subscription in enabledSubscriptions where allNodesRequested.contains(subscription.id) {
                let locations = locationsBySubscription[subscription.id] ?? []
                if locations.isEmpty {
                    warnings.append("Subscription '\(subscription.name)' is referenced but has no nodes")
                }
                var tags: [String] = []
                for location in locations {
                    if let tag = emit(location) {
                        tags.append(tag)
                    }
                }
                subscriptionNodeTags[subscription.id] = tags
                selectableNodeTags[subscription.id] = tags
            }

            for request in specificRequests {
                guard let location = locationsBySubscription[request.subscriptionID]?.first(where: {
                    $0.node.nodeKey == request.nodeKey
                }) else {
                    continue
                }
                guard let tag = emit(location) else {
                    continue
                }
                specificTags[request] = tag
                var selectable = selectableNodeTags[request.subscriptionID] ?? []
                if !selectable.contains(tag) {
                    selectable.append(tag)
                }
                selectableNodeTags[request.subscriptionID] = selectable
            }
        }

        private func emit(_ location: NodeLocation) -> String? {
            let identityKey = location.identityKey
            if let existing = emittedTagsByIdentity[identityKey] {
                return existing
            }
            if visitingIdentities.contains(identityKey) {
                warnings.append(
                    "Detour cycle detected at node '\(location.node.name)' (\(location.node.nodeKey))"
                )
                return nil
            }

            let tag = makeNodeTag(for: location)
            visitingIdentities.insert(identityKey)
            defer { visitingIdentities.remove(identityKey) }

            var detourTag: String?
            if let detourKey = trimmed(location.node.detourNodeKey) {
                if let detourLocation = findDetourLocation(
                    nodeKey: detourKey,
                    preferring: location.subscriptionID
                ) {
                    if detourLocation.identityKey == identityKey {
                        warnings.append(
                            "Node '\(location.node.name)' references itself as detour '\(detourKey)'; ignoring detour"
                        )
                    } else {
                        detourTag = emit(detourLocation)
                        if detourTag == nil {
                            warnings.append(
                                "Detour node '\(detourKey)' for '\(location.node.name)' could not be compiled"
                            )
                        }
                    }
                } else {
                    warnings.append(
                        "Detour node '\(detourKey)' referenced by '\(location.node.name)' was not found"
                    )
                }
            }

            guard let built = buildNode(
                location: location,
                tag: tag,
                detourTag: detourTag
            ) else {
                return nil
            }

            switch built.kind {
            case .outbound:
                outbounds.append(built.dictionary)
            case .endpoint:
                endpoints.append(built.dictionary)
            }

            emittedTagsByIdentity[identityKey] = tag
            if let existing = outboundTagsByNodeKey[location.node.nodeKey] {
                if existing != tag {
                    warnings.append(
                        "nodeKey '\(location.node.nodeKey)' appears in multiple subscriptions; outboundTagsByNodeKey keeps '\(existing)'"
                    )
                }
            } else {
                outboundTagsByNodeKey[location.node.nodeKey] = tag
            }
            return tag
        }

        private func findDetourLocation(nodeKey: String, preferring subscriptionID: UUID) -> NodeLocation? {
            if let sameSubscription = locationsBySubscription[subscriptionID]?.first(where: {
                $0.node.nodeKey == nodeKey
            }) {
                return sameSubscription
            }
            if let byNodeKey = locationsByNodeKey[nodeKey]?.first {
                return byNodeKey
            }
            // Clash imports populate detourNodeKey with the referenced proxy name.
            let strippedKey = ServerNode.stripDynamicCounters(from: nodeKey)
            if let sameSubscriptionByName = locationsBySubscription[subscriptionID]?.first(where: {
                $0.node.name == nodeKey
                    || $0.node.strippedName == nodeKey
                    || $0.node.strippedName == strippedKey
            }) {
                return sameSubscriptionByName
            }
            for subscription in enabledSubscriptions {
                if let match = locationsBySubscription[subscription.id]?.first(where: {
                    $0.node.name == nodeKey
                        || $0.node.strippedName == nodeKey
                        || $0.node.strippedName == strippedKey
                }) {
                    return match
                }
            }
            return nil
        }

        private func makeNodeTag(for location: NodeLocation) -> String {
            let subShort = Self.shortSubscriptionID(location.subscriptionID)
            let sourceName = trimmed(location.node.strippedName) ?? trimmed(location.node.name) ?? "node"
            var slug = ""
            var lastWasDash = false
            for byte in sourceName.lowercased().utf8 {
                if (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) {
                    if let scalar = UnicodeScalar(Int(byte)) {
                        slug.unicodeScalars.append(scalar)
                    }
                    lastWasDash = false
                } else if !slug.isEmpty, !lastWasDash {
                    slug.append("-")
                    lastWasDash = true
                }
            }
            slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            if slug.count > 24 {
                slug = String(slug.prefix(24)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            }
            if slug.isEmpty {
                slug = "node"
            }
            let hashInput = "\(location.subscriptionID.uuidString.lowercased())|\(location.node.nodeKey)"
            let hash = String(Self.fnv1a64Hex(hashInput).prefix(8))
            return "node_\(subShort)_\(slug)_\(hash)"
        }

        // MARK: Subscription Groups

        private func buildSubscriptionGroups() {
            for subscription in enabledSubscriptions {
                let selectable = selectableNodeTags[subscription.id] ?? []
                guard !selectable.isEmpty else {
                    if allNodesRequested.contains(subscription.id) {
                        warnings.append(
                            "Subscription '\(subscription.name)' produced no valid outbounds for its selector group"
                        )
                    }
                    continue
                }

                let subShort = Self.shortSubscriptionID(subscription.id)
                var autoTag: String?

                if autoRequested.contains(subscription.id) {
                    let allNodeTags = subscriptionNodeTags[subscription.id] ?? selectable
                    if !allNodeTags.isEmpty {
                        let tag = "sub_\(subShort)__auto"
                        let dictionary: [String: Any] = [
                            "type": "urltest",
                            "tag": tag,
                            "outbounds": allNodeTags,
                            "url": config.settings.effectivePingTestURL,
                            "interval": "10m",
                            "tolerance": 100,
                            "idle_timeout": "30m",
                        ]
                        autoGroupDictionaries.append(dictionary)
                        autoTags[subscription.id] = tag
                        autoTag = tag
                    }
                }

                let selectTag = "sub_\(subShort)__select"
                var members: [String] = []
                if let autoTag {
                    members.append(autoTag)
                }
                for tag in selectable where !members.contains(tag) {
                    members.append(tag)
                }
                guard !members.isEmpty else {
                    continue
                }

                var defaultTag: String?
                if let selectedKey = trimmed(subscription.selectedNodeKey) {
                    if let location = locationsBySubscription[subscription.id]?.first(where: {
                        $0.node.nodeKey == selectedKey
                    }), let selectedTag = emittedTagsByIdentity[location.identityKey],
                       members.contains(selectedTag) {
                        defaultTag = selectedTag
                    } else {
                        warnings.append(
                            "Subscription '\(subscription.name)' selectedNodeKey '\(selectedKey)' is not available in its selector group"
                        )
                    }
                }
                if defaultTag == nil {
                    defaultTag = autoTag ?? members.first
                }

                var selector: [String: Any] = [
                    "type": "selector",
                    "tag": selectTag,
                    "outbounds": members,
                ]
                if let defaultTag {
                    selector["default"] = defaultTag
                }
                selectGroupDictionaries.append(selector)
                subscriptionSelectMembers[selectTag] = Set(members)
                selectTags[subscription.id] = selectTag
            }
        }

        // MARK: Target Resolution

        private func resolveTarget(_ target: RouteTarget) -> TargetResolution {
            switch target {
            case .direct:
                return .outbound("direct")
            case .block:
                return .reject
            case .globalProxy:
                return .outbound("global-proxy")
            case .subscriptionAuto(let subscriptionID):
                if let tag = autoTags[subscriptionID] {
                    return .outbound(tag)
                }
                warnOnce(
                    key: "missing-auto-\(subscriptionID.uuidString)",
                    message: "subscriptionAuto target for \(subscriptionID.uuidString) has no compiled urltest group; blocking traffic"
                )
                return .reject
            case .subscriptionSelect(let subscriptionID):
                if let tag = selectTags[subscriptionID] {
                    return .outbound(tag)
                }
                warnOnce(
                    key: "missing-select-\(subscriptionID.uuidString)",
                    message: "subscriptionSelect target for \(subscriptionID.uuidString) has no compiled selector group; blocking traffic"
                )
                return .reject
            case .specificServer(let subscriptionID, let nodeKey, let fallbackToSubAuto):
                let request = SpecificNodeRequest(
                    subscriptionID: subscriptionID,
                    nodeKey: nodeKey,
                    fallbackToSubAuto: fallbackToSubAuto
                )
                if let tag = specificTags[request] {
                    return .outbound(tag)
                }
                if fallbackToSubAuto, let autoTag = autoTags[subscriptionID] {
                    return .outbound(autoTag)
                }
                let reason = fallbackToSubAuto
                    ? "no compiled urltest group is available; blocking traffic"
                    : "blocking traffic because fallbackToSubAuto is false"
                warnOnce(
                    key: "missing-specific-\(subscriptionID.uuidString)|\(nodeKey)|\(fallbackToSubAuto)",
                    message: "specificServer nodeKey '\(nodeKey)' was not found in subscription \(subscriptionID.uuidString); \(reason)"
                )
                return .reject
            }
        }

        private func warnOnce(key: String, message: String) {
            if resolutionWarningKeys.insert(key).inserted {
                warnings.append(message)
            }
        }

        // MARK: Global Proxy

        private func buildGlobalAndVPNSelectors() -> (globalProxy: [String: Any], vpnOutbound: [String: Any]?) {
            var proxyMembers: [String] = []
            func appendUnique(_ tag: String?) {
                guard let tag,
                      !tag.isEmpty,
                      tag != "global-proxy",
                      tag != "vpn-outbound",
                      tag != "direct",
                      !proxyMembers.contains(tag) else {
                    return
                }
                proxyMembers.append(tag)
            }

            var activeProxyTag: String?
            var activeTargetUnresolved = false
            switch config.activeGlobalTarget {
            case .subscriptionAuto, .subscriptionSelect, .specificServer:
                switch resolveTarget(config.activeGlobalTarget) {
                case .outbound(let tag) where tag != "direct" && tag != "global-proxy":
                    activeProxyTag = tag
                    appendUnique(tag)
                case .reject, .outbound:
                    activeTargetUnresolved = true
                }
            case .direct, .block, .globalProxy:
                break
            }

            for appRule in config.appRules where appRule.enabled {
                if case .outbound(let tag) = resolveTarget(appRule.target),
                   tag != "direct", tag != "global-proxy" {
                    appendUnique(tag)
                }
            }

            if config.settings.routingMode != .appOnly {
                for hostRule in config.hostRules where hostRule.enabled {
                    if case .outbound(let tag) = resolveTarget(hostRule.target),
                       tag != "direct", tag != "global-proxy" {
                        appendUnique(tag)
                    }
                }
                for ruleSet in config.ruleSets where ruleSet.enabled {
                    if case .outbound(let tag) = resolveTarget(ruleSet.effectiveTarget),
                       tag != "direct", tag != "global-proxy" {
                        appendUnique(tag)
                    }
                }
            }

            for subscription in enabledSubscriptions {
                appendUnique(autoTags[subscription.id])
            }
            for subscription in enabledSubscriptions {
                appendUnique(selectTags[subscription.id])
            }
            for request in specificRequests {
                appendUnique(specificTags[request])
            }

            if let fallbackSubscriptionID {
                appendUnique(selectTags[fallbackSubscriptionID])
                for tag in subscriptionNodeTags[fallbackSubscriptionID] ?? [] {
                    appendUnique(tag)
                }
            }

            if activeTargetUnresolved {
                // Keep global-proxy and vpn-outbound strictly locked to `block` so
                // sing-box selector cache cannot restore a stale proxy or leak direct.
                needsBlockOutbound = true
                let blockedGlobal: [String: Any] = [
                    "type": "selector",
                    "tag": "global-proxy",
                    "outbounds": ["block"],
                    "default": "block",
                ]
                let blockedVPN: [String: Any] = [
                    "type": "selector",
                    "tag": "vpn-outbound",
                    "outbounds": ["block"],
                    "default": "block",
                ]
                return (blockedGlobal, blockedVPN)
            }

            var globalMembers = proxyMembers
            globalMembers.append("direct")

            let fallbackDefault = fallbackDefaultTag(members: globalMembers)
            let defaultTag: String
            switch config.activeGlobalTarget {
            case .direct, .block:
                defaultTag = "direct"
            case .globalProxy:
                defaultTag = fallbackDefault
                    ?? proxyMembers.first
                    ?? "direct"
            case .subscriptionAuto, .subscriptionSelect, .specificServer:
                defaultTag = activeProxyTag ?? "direct"
            }

            let safeGlobalDefault = globalMembers.contains(defaultTag)
                ? defaultTag
                : (globalMembers.first ?? "direct")
            let globalProxy: [String: Any] = [
                "type": "selector",
                "tag": "global-proxy",
                "outbounds": globalMembers,
                "default": safeGlobalDefault,
            ]

            let vpnOutbound: [String: Any]?
            if !proxyMembers.isEmpty {
                let vpnDefault = activeProxyTag
                    ?? fallbackDefaultTag(members: proxyMembers)
                    ?? proxyMembers[0]
                vpnOutbound = [
                    "type": "selector",
                    "tag": "vpn-outbound",
                    "outbounds": proxyMembers,
                    "default": proxyMembers.contains(vpnDefault) ? vpnDefault : proxyMembers[0],
                ]
            } else if hasAnyProxyNode || needsBlockOutbound {
                needsBlockOutbound = true
                vpnOutbound = [
                    "type": "selector",
                    "tag": "vpn-outbound",
                    "outbounds": ["block"],
                    "default": "block",
                ]
            } else {
                vpnOutbound = nil
            }

            return (globalProxy, vpnOutbound)
        }

        private func fallbackDefaultTag(members: [String]) -> String? {
            guard let subscriptionID = fallbackSubscriptionID,
                  let subscription = enabledSubscriptionByID[subscriptionID] else {
                return nil
            }
            if let selectedKey = trimmed(subscription.selectedNodeKey),
               let location = locationsBySubscription[subscriptionID]?.first(where: {
                   $0.node.nodeKey == selectedKey
               }),
               let tag = emittedTagsByIdentity[location.identityKey],
               members.contains(tag) {
                return tag
            }
            if let selectTag = selectTags[subscriptionID], members.contains(selectTag) {
                return selectTag
            }
            if let firstNodeTag = subscriptionNodeTags[subscriptionID]?.first,
               members.contains(firstNodeTag) {
                return firstNodeTag
            }
            return nil
        }

        private var hasAnyProxyNode: Bool {
            if !endpoints.isEmpty {
                return true
            }
            let nonProxyTypes: Set<String> = ["direct", "selector", "urltest", "block", "dns"]
            return outbounds.contains { dictionary in
                let type = (dictionary["type"] as? String)?.lowercased() ?? ""
                return !nonProxyTypes.contains(type)
            }
        }

        private var strictKillSwitchSuppressesDirect: Bool {
            config.settings.tunnelMode == .tun
                && config.settings.effectiveKillSwitchEnabled
                && (hasAnyProxyNode || needsBlockOutbound)
        }

        private static let localLANSuffixes: Set<String> = [
            "local",
            "lan",
            "localhost",
            "home.arpa",
            "internal",
            "localdomain",
            "arpa",
        ]

        private func isLocalLANBypassDomain(_ domain: String) -> Bool {
            let normalized = domain
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                .lowercased()
            return Self.localLANSuffixes.contains(normalized)
        }

        private static let knownPureDomainRuleSetTags: Set<String> = [
            "roscomvpn-ru",
            "roscomvpn-whitelist",
            "roscomvpn-geoblock-ru",
            "roscomvpn-torrent",
            "roscomvpn-push",
            "roscomvpn-ads",
            "roscomvpn-youtube",
            "roscomvpn-twitch",
            "roscomvpn-github",
            "roscomvpn-steam",
        ]

        private func isDomainOnlyRuleSetTag(_ tag: String) -> Bool {
            let lower = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lower.isEmpty else {
                return false
            }
            // Strict allowlist: sing-box 1.14 fails to start if any IP/CIDR rule_set
            // (including unknown custom .srs files) is referenced in dns.rules.
            if lower.hasPrefix("geosite-") {
                return true
            }
            return Self.knownPureDomainRuleSetTags.contains(lower)
        }

        // MARK: Route

        private func buildRouteRules() -> [[String: Any]] {
            var rules: [[String: Any]] = [
                ["action": "sniff"],
                ["protocol": "dns", "action": "hijack-dns"],
                ["ip_is_private": true, "outbound": "direct"],
            ]

            let activeAppRules = config.appRules
                .filter(\.enabled)
                .map { appRule in
                    (appRule, cleanList(appRule.domainSuffixes))
                }

            for (appRule, suffixes) in activeAppRules where !suffixes.isEmpty {
                var rule: [String: Any] = [:]
                guard applyAppMatcher(appRule.matchType, to: &rule) else {
                    continue
                }
                var target: [String: Any] = [:]
                applyTarget(appRule.target, to: &target)
                rules.append(SingBoxConfigCompiler.compoundRule(matcher: rule, suffixes: suffixes, target: target))
                appendExtraProcessRules(
                    for: appRule,
                    domainSuffixes: suffixes,
                    to: &rules
                )
            }

            for (appRule, suffixes) in activeAppRules where suffixes.isEmpty {
                var rule: [String: Any] = [:]
                guard applyAppMatcher(appRule.matchType, to: &rule) else {
                    continue
                }
                applyTarget(appRule.target, to: &rule)
                rules.append(rule)
                appendExtraProcessRules(
                    for: appRule,
                    domainSuffixes: suffixes,
                    to: &rules
                )
            }

            // Ensure background .srs rule-set prefetch requests from NativeVPNApp over mixed-in
            // always use the VPN-only selector (never direct), even when defaultUnmatchedDirect == true
            // or activeGlobalTarget == .direct.
            if hasAnyProxyNode || needsBlockOutbound {
                var remoteRuleSetHostSet = Set(config.ruleSets.compactMap { def -> String? in
                    guard def.enabled,
                          trimmed(def.localFileName) == nil,
                          let rawURL = trimmed(def.remoteURL),
                          let host = URL(string: rawURL)?.host?.lowercased(),
                          !host.isEmpty else {
                        return nil
                    }
                    return host
                })
                if !remoteRuleSetHostSet.isEmpty {
                    // Keep redirect targets allowed by AppViewModel's prefetch delegate routed through vpn-outbound.
                    remoteRuleSetHostSet.formUnion([
                        "cdn.jsdelivr.net",
                        "raw.githubusercontent.com",
                        "objects.githubusercontent.com",
                        "github.com",
                    ])
                    rules.append([
                        "inbound": ["mixed-in"],
                        "process_name": ["NativeVPNApp"],
                        "domain": remoteRuleSetHostSet.sorted(),
                        "outbound": "vpn-outbound",
                    ])
                }
            }

            if config.settings.routingMode != .appOnly {
                var hostRuleHandledRuleSets: Set<String> = []
                for hostRule in config.hostRules where hostRule.enabled {
                    let tldFallbacks = geositeTLDFallbacks(for: hostRule)
                    if hostRule.matchKind == .ruleSet {
                        for rawValue in hostRule.values {
                            if let tag = trimmed(rawValue) {
                                hostRuleHandledRuleSets.insert(tag)
                            }
                        }
                    }
                    if var rule = buildHostMatcher(for: hostRule, allowIPAndPort: true) {
                        applyTarget(hostRule.target, to: &rule)
                        rules.append(rule)
                    }
                    for suffixes in tldFallbacks {
                        appendGeositeTLDFallback(
                            suffixes: suffixes,
                            target: hostRule.target,
                            to: &rules
                        )
                    }
                }

                // Auto-emit rules for enabled Rule-Sets not already referenced by an explicit HostRule.
                for ruleSet in config.ruleSets where ruleSet.enabled {
                    guard let tag = trimmed(ruleSet.tag),
                          let definition = enabledRuleSets[tag],
                          !usedRuleSets.contains(tag),
                          !hostRuleHandledRuleSets.contains(tag) else {
                        continue
                    }
                    if isRuleSetAvailableForCompilation(definition) {
                        usedRuleSets.insert(tag)
                        var rule: [String: Any] = ["rule_set": [tag]]
                        applyTarget(ruleSet.effectiveTarget, to: &rule)
                        rules.append(rule)
                    } else {
                        warnOnce(
                            key: "uncached-ruleset-\(tag)",
                            message: "Rule set '\(tag)' is not cached yet; will activate automatically after background prefetch"
                        )
                    }

                    // Regional geosite rule sets do not cover every TLD, so add their
                    // well-known suffixes (for example .ru / .cn / .ir) as a fallback.
                    if let suffixes = geositeTLDSuffixes(forTag: tag) {
                        appendGeositeTLDFallback(
                            suffixes: suffixes,
                            target: ruleSet.effectiveTarget,
                            to: &rules
                        )
                    }
                }
            }

            return rules
        }

        private func appendExtraProcessRules(
            for appRule: AppRule,
            domainSuffixes: [String],
            to rules: inout [[String: Any]]
        ) {
            for var rule in makeExtraProcessRules(
                for: appRule,
                domainSuffixes: domainSuffixes
            ) {
                applyTarget(appRule.target, to: &rule)
                rules.append(rule)
            }
        }

        private func makeExtraProcessRules(
            for appRule: AppRule,
            domainSuffixes: [String]
        ) -> [[String: Any]] {
            var seen = Set<String>()
            var bundlePaths: [String] = []
            var exactPaths: [String] = []
            var rules: [[String: Any]] = []

            for rawPath in appRule.effectiveExtraProcessPaths {
                guard let path = normalizeExtraProcessPath(rawPath),
                      seen.insert(path).inserted else {
                    continue
                }
                if path.lowercased().hasSuffix(".app") {
                    bundlePaths.append(path)
                } else {
                    exactPaths.append(path)
                }
            }

            if !bundlePaths.isEmpty {
                var bundleRule: [String: Any] = [
                    "process_path_regex": bundlePaths.map { "^\(escapeRegex($0))/" },
                ]
                if !domainSuffixes.isEmpty {
                    bundleRule["domain_suffix"] = domainSuffixes
                }
                rules.append(bundleRule)
            }

            if !exactPaths.isEmpty {
                var exactRule: [String: Any] = [
                    "process_path": exactPaths,
                ]
                if !domainSuffixes.isEmpty {
                    exactRule["domain_suffix"] = domainSuffixes
                }
                rules.append(exactRule)
            }

            return rules
        }

        private func normalizeExtraProcessPath(_ rawPath: String) -> String? {
            guard let clean = trimmed(rawPath) else {
                return nil
            }
            let expanded = (clean as NSString).expandingTildeInPath
            var normalized = URL(fileURLWithPath: expanded).standardizedFileURL.path
            while normalized.count > 1, normalized.hasSuffix("/") {
                normalized.removeLast()
            }
            return normalized.isEmpty ? nil : normalized
        }

        private func geositeTLDFallbacks(for hostRule: HostRule) -> [[String]] {
            guard hostRule.matchKind == .ruleSet else { return [] }
            var seenTags = Set<String>()
            var fallbacks: [[String]] = []
            for rawValue in hostRule.values {
                guard let tag = trimmed(rawValue),
                      enabledRuleSets[tag] != nil,
                      seenTags.insert(tag.lowercased()).inserted,
                      let suffixes = geositeTLDSuffixes(forTag: tag) else {
                    continue
                }
                fallbacks.append(suffixes)
            }
            return fallbacks
        }

        private func geositeTLDSuffixes(forTag rawTag: String) -> [String]? {
            switch rawTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "geosite-ru", "roscomvpn-ru":
                return ["ru", "xn--p1ai", "su"]
            case "geosite-cn":
                return ["cn"]
            case "geosite-ir":
                return ["ir"]
            default:
                return nil
            }
        }

        private func appendGeositeTLDFallback(
            suffixes: [String],
            target: RouteTarget,
            to rules: inout [[String: Any]]
        ) {
            var tldRule: [String: Any] = ["domain_suffix": suffixes]
            applyTarget(target, to: &tldRule)
            rules.append(tldRule)
        }

        private func applyTarget(_ target: RouteTarget, to rule: inout [String: Any]) {
            if target == .direct && strictKillSwitchSuppressesDirect {
                warnOnce(
                    key: "kill-switch-direct-override",
                    message: "Direct split-tunnel rules are routed through VPN while Kill Switch is enabled to avoid pf blackholing"
                )
                rule["outbound"] = "global-proxy"
                return
            }
            switch resolveTarget(target) {
            case .reject:
                rule["action"] = "reject"
            case .outbound(let tag):
                rule["outbound"] = tag
            }
        }

        @discardableResult
        private func applyAppMatcher(_ matchType: AppMatchType, to rule: inout [String: Any]) -> Bool {
            switch matchType {
            case .bundlePrefix(let rawPath):
                guard let path = trimmed(rawPath) else {
                    warnings.append("Skipping app rule with empty bundlePrefix path")
                    return false
                }
                var normalizedPath = path
                while normalizedPath.count > 1, normalizedPath.hasSuffix("/") {
                    normalizedPath.removeLast()
                }
                let escaped = escapeRegex(normalizedPath)
                let pattern = escaped == "/" ? "^/" : "^\(escaped)/"
                rule["process_path_regex"] = [pattern]
                return true
            case .exactPath(let rawPath):
                guard let path = trimmed(rawPath) else {
                    warnings.append("Skipping app rule with empty exactPath")
                    return false
                }
                let expanded = (path as NSString).expandingTildeInPath
                let resolved = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path
                var paths = [expanded]
                if resolved != expanded {
                    paths.append(resolved)
                }
                rule["process_path"] = paths
                return true
            case .processName(let rawName):
                guard let name = trimmed(rawName) else {
                    warnings.append("Skipping app rule with empty processName")
                    return false
                }
                // If user pasted a filesystem path into processName (e.g. "/Users/.../ag_proxy"),
                // route via process_path / process_path_regex because sing-box process_name only matches basename.
                if name.contains("/") || name.hasPrefix("~") {
                    let expanded = (name as NSString).expandingTildeInPath
                    let resolved = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path
                    if expanded.lowercased().hasSuffix(".app") || resolved.lowercased().hasSuffix(".app") {
                        var patterns = ["^\(escapeRegex(expanded.hasSuffix("/") ? expanded : expanded + "/"))"]
                        if resolved != expanded {
                            let resolvedPrefix = resolved.hasSuffix("/") ? resolved : resolved + "/"
                            patterns.append("^\(escapeRegex(resolvedPrefix))")
                        }
                        rule["process_path_regex"] = patterns
                    } else {
                        var paths = [expanded]
                        if resolved != expanded {
                            paths.append(resolved)
                        }
                        rule["process_path"] = paths
                    }
                } else {
                    rule["process_name"] = [name]
                }
                return true
            case .systemPreset(let preset):
                let patterns = preset.processPathRegexes
                guard !patterns.isEmpty else {
                    warnings.append("Skipping system preset app rule with no process regexes")
                    return false
                }
                rule["process_path_regex"] = patterns
                return true
            }
        }

        private func buildHostMatcher(
            for hostRule: HostRule,
            allowIPAndPort: Bool
        ) -> [String: Any]? {
            let values = cleanList(hostRule.values)
            guard !values.isEmpty else {
                warnings.append("Skipping host rule '\(hostRule.name)' with no values")
                return nil
            }

            switch hostRule.matchKind {
            case .domain:
                return ["domain": values]
            case .domainSuffix:
                return ["domain_suffix": values]
            case .domainKeyword:
                return ["domain_keyword": values]
            case .domainRegex:
                return ["domain_regex": values]
            case .ipCIDR:
                guard allowIPAndPort else {
                    return nil
                }
                return ["ip_cidr": values]
            case .port:
                guard allowIPAndPort else {
                    return nil
                }
                var ports: [Int] = []
                var ranges: [String] = []
                for value in values {
                    if let port = Int(value), (0...65535).contains(port) {
                        ports.append(port)
                    } else if let range = parsePortRange(value) {
                        ranges.append(range)
                    } else {
                        warnings.append(
                            "Host rule '\(hostRule.name)' contains invalid port value '\(value)'"
                        )
                    }
                }
                guard !ports.isEmpty || !ranges.isEmpty else {
                    return nil
                }
                var rule: [String: Any] = [:]
                if !ports.isEmpty {
                    rule["port"] = ports
                }
                if !ranges.isEmpty {
                    rule["port_range"] = ranges
                }
                return rule
            case .ruleSet:
                guard let ruleSets = resolveRuleSetValues(values, source: "host rule '\(hostRule.name)'") else {
                    return nil
                }
                return ["rule_set": ruleSets]
            }
        }

        private func resolveRuleSetValues(_ values: [String], source: String) -> [String]? {
            var resolved: [String] = []
            for value in values {
                if let definition = enabledRuleSets[value] {
                    guard isRuleSetAvailableForCompilation(definition) else {
                        warnOnce(
                            key: "uncached-ruleset-\(value)",
                            message: "Rule set '\(value)' is not cached yet; will activate automatically after background prefetch"
                        )
                        continue
                    }
                    if !resolved.contains(value) {
                        resolved.append(value)
                    }
                    usedRuleSets.insert(value)
                } else if config.ruleSets.contains(where: { $0.tag == value }) {
                    warnings.append("\(source) references disabled rule set '\(value)'; ignoring it")
                } else {
                    warnings.append("\(source) references missing rule set '\(value)'; ignoring it")
                }
            }
            return resolved.isEmpty ? nil : resolved
        }

        // MARK: DNS

        private func buildDNSDictionary(hasAnyProxy: Bool) -> [String: Any] {
            let dnsConfig = config.settings.dns
            var servers: [[String: Any]] = []

            let bootstrapInput = trimmed(dnsConfig.bootstrapDNS) ?? "local"
            let bootstrapSpec: ParsedDNSServer
            if bootstrapInput.lowercased() == "local" || bootstrapInput.lowercased() == "system" {
                bootstrapSpec = ParsedDNSServer(
                    type: "local",
                    server: nil,
                    port: nil,
                    path: nil,
                    tlsServerName: nil
                )
            } else if let parsed = parseDNSServerSpec(bootstrapInput, defaultPort: 53) {
                if parsed.type == "udp" {
                    bootstrapSpec = parsed
                } else {
                    bootstrapSpec = ParsedDNSServer(
                        type: "udp",
                        server: parsed.server,
                        port: 53,
                        path: nil,
                        tlsServerName: nil
                    )
                }
            } else {
                warnings.append("Invalid bootstrap DNS '\(bootstrapInput)'; falling back to local resolver")
                bootstrapSpec = ParsedDNSServer(
                    type: "local",
                    server: nil,
                    port: nil,
                    path: nil,
                    tlsServerName: nil
                )
            }
            servers.append(makeDNSServerDictionary(spec: bootstrapSpec, tag: "dns-bootstrap", detour: nil))

            let directInput = trimmed(dnsConfig.directDNSServer) ?? "local"
            let directSpec: ParsedDNSServer
            if directInput.lowercased() == "local" || directInput.lowercased() == "system" {
                directSpec = ParsedDNSServer(
                    type: "local",
                    server: nil,
                    port: nil,
                    path: nil,
                    tlsServerName: nil
                )
            } else if let parsed = parseDNSServerSpec(directInput, defaultPort: 53) {
                directSpec = parsed
            } else {
                warnings.append("Invalid direct DNS '\(directInput)'; falling back to local resolver")
                directSpec = ParsedDNSServer(
                    type: "local",
                    server: nil,
                    port: nil,
                    path: nil,
                    tlsServerName: nil
                )
            }
            let directDetour = directSpec.type == "local" ? nil : "direct"
            servers.append(makeDNSServerDictionary(spec: directSpec, tag: "dns-direct", detour: directDetour))

            let remoteInput = trimmed(dnsConfig.remoteDNSServer) ?? "https://1.1.1.1/dns-query"
            let remoteSpec: ParsedDNSServer
            if remoteInput.lowercased() == "local" || remoteInput.lowercased() == "system" {
                if hasAnyProxy {
                    warnings.append(
                        "Remote DNS '\(remoteInput)' cannot be detoured through VPN; falling back to https://1.1.1.1/dns-query"
                    )
                    remoteSpec = ParsedDNSServer(
                        type: "https",
                        server: "1.1.1.1",
                        port: 443,
                        path: "/dns-query",
                        tlsServerName: nil
                    )
                } else {
                    remoteSpec = ParsedDNSServer(
                        type: "local",
                        server: nil,
                        port: nil,
                        path: nil,
                        tlsServerName: nil
                    )
                }
            } else if let parsed = parseDNSServerSpec(remoteInput, defaultPort: 443) {
                remoteSpec = parsed
            } else {
                warnings.append(
                    "Invalid remote DNS '\(remoteInput)'; falling back to https://1.1.1.1/dns-query"
                )
                remoteSpec = ParsedDNSServer(
                    type: "https",
                    server: "1.1.1.1",
                    port: 443,
                    path: "/dns-query",
                    tlsServerName: nil
                )
            }
            let remoteDetour: String? = remoteSpec.type == "local"
                ? nil
                : (hasAnyProxy ? "vpn-outbound" : "direct")
            servers.append(makeDNSServerDictionary(spec: remoteSpec, tag: "dns-remote", detour: remoteDetour))

            if effectiveFakeIP {
                servers.append([
                    "type": "fakeip",
                    "tag": "dns-fakeip",
                    "inet4_range": "198.18.0.0/16",
                    "inet6_range": "fc00::/113",
                ])
            }

            var rules: [[String: Any]] = []

            if !strictKillSwitchSuppressesDirect {
                // Match buildRouteRules() priority: app rules are evaluated before host/rule-set rules.
                for appRule in config.appRules where appRule.enabled && appRule.target == .direct {
                    let suffixes = cleanList(appRule.domainSuffixes)
                    var dnsRule: [String: Any] = [:]
                    guard applyAppMatcher(appRule.matchType, to: &dnsRule) else {
                        continue
                    }
                    if !suffixes.isEmpty {
                        dnsRule["domain_suffix"] = suffixes
                    }
                    dnsRule["action"] = "route"
                    dnsRule["server"] = "dns-direct"
                    rules.append(dnsRule)

                    for var extraRule in makeExtraProcessRules(
                        for: appRule,
                        domainSuffixes: suffixes
                    ) {
                        extraRule["action"] = "route"
                        extraRule["server"] = "dns-direct"
                        rules.append(extraRule)
                    }
                }

                // Only pure domain matchers belong in dns.rules; sing-box 1.14 rejects any rule_set
                // containing IP/CIDR entries (such as geoip-ru / geoip-cn / geoip-ir) in DNS rules.
                if config.settings.routingMode != .appOnly {
                    var overriddenRuleSetTags: Set<String> = []
                    for hostRule in config.hostRules where hostRule.enabled && hostRule.matchKind == .ruleSet {
                        for rawValue in hostRule.values {
                            if let tag = trimmed(rawValue) {
                                overriddenRuleSetTags.insert(tag)
                            }
                        }
                    }

                    let autoDirectDomainRuleSets = config.ruleSets.filter { ruleSet in
                        guard ruleSet.enabled && ruleSet.effectiveTarget == .direct,
                              let tag = trimmed(ruleSet.tag),
                              enabledRuleSets[tag] != nil,
                              !overriddenRuleSetTags.contains(tag),
                              isDomainOnlyRuleSetTag(tag) else {
                            return false
                        }
                        return true
                    }

                    let enabledHostRules = config.hostRules.filter(\.enabled)
                    func appendProxyDNSRule(matcher: [String: Any]) {
                        if effectiveFakeIP {
                            var fakeIPRule = matcher
                            fakeIPRule["query_type"] = ["A", "AAAA"]
                            fakeIPRule["action"] = "route"
                            fakeIPRule["server"] = "dns-fakeip"
                            fakeIPRule["rewrite_ttl"] = 1
                            rules.append(fakeIPRule)
                        }
                        var remoteRule = matcher
                        remoteRule["action"] = "route"
                        remoteRule["server"] = "dns-remote"
                        rules.append(remoteRule)
                    }

                    for (index, hostRule) in enabledHostRules.enumerated() {
                        if hostRule.target == .direct {
                            if hostRule.matchKind == .ruleSet {
                                let domainRuleSetTags = cleanList(hostRule.values).filter { tag in
                                    enabledRuleSets[tag] != nil && isDomainOnlyRuleSetTag(tag)
                                }
                                guard !domainRuleSetTags.isEmpty else {
                                    continue
                                }
                                var allUniqueTags: [String] = []
                                var availableTags: [String] = []
                                for tag in domainRuleSetTags {
                                    if !allUniqueTags.contains(tag) {
                                        allUniqueTags.append(tag)
                                    }
                                    if let definition = enabledRuleSets[tag],
                                       isRuleSetAvailableForCompilation(definition) {
                                        if !availableTags.contains(tag) {
                                            availableTags.append(tag)
                                            usedRuleSets.insert(tag)
                                        }
                                    } else {
                                        warnOnce(
                                            key: "uncached-ruleset-\(tag)",
                                            message: "Rule set '\(tag)' is not cached yet; will activate automatically after background prefetch"
                                        )
                                    }
                                }
                                if !availableTags.isEmpty {
                                    rules.append([
                                        "rule_set": availableTags,
                                        "action": "route",
                                        "server": "dns-direct",
                                    ])
                                }
                                for tag in allUniqueTags {
                                    if let suffixes = geositeTLDSuffixes(forTag: tag) {
                                        rules.append([
                                            "domain_suffix": suffixes,
                                            "action": "route",
                                            "server": "dns-direct",
                                        ])
                                    }
                                }
                                continue
                            }

                            guard let matcher = buildHostMatcher(for: hostRule, allowIPAndPort: false),
                                  !matcher.isEmpty else {
                                continue
                            }
                            var dnsRule = matcher
                            dnsRule["action"] = "route"
                            dnsRule["server"] = "dns-direct"
                            rules.append(dnsRule)
                        } else if hostRule.target != .block, hasAnyProxy {
                            // Preserve first-match parity: a Proxy rule above a lower Direct rule
                            // (e.g. rutracker.ru -> VPN above roscomvpn-ru -> Direct) must resolve
                            // via FakeIP/dns-remote so it never leaks to ISP dns-direct.
                            let hasDirectAfter = enabledHostRules[(index + 1)...].contains(where: { $0.target == .direct })
                                || !autoDirectDomainRuleSets.isEmpty
                            guard hasDirectAfter else { continue }

                            if hostRule.matchKind == .ruleSet {
                                let domainRuleSetTags = cleanList(hostRule.values).filter { tag in
                                    guard let definition = enabledRuleSets[tag],
                                          isDomainOnlyRuleSetTag(tag) else {
                                        return false
                                    }
                                    if isRuleSetAvailableForCompilation(definition) {
                                        return true
                                    }
                                    warnOnce(
                                        key: "uncached-ruleset-\(tag)",
                                        message: "Rule set '\(tag)' is not cached yet; will activate automatically after background prefetch"
                                    )
                                    return false
                                }
                                guard !domainRuleSetTags.isEmpty else { continue }
                                var uniqueTags: [String] = []
                                for tag in domainRuleSetTags where !uniqueTags.contains(tag) {
                                    uniqueTags.append(tag)
                                    usedRuleSets.insert(tag)
                                }
                                appendProxyDNSRule(matcher: ["rule_set": uniqueTags])
                            } else if let matcher = buildHostMatcher(for: hostRule, allowIPAndPort: false),
                                      !matcher.isEmpty {
                                appendProxyDNSRule(matcher: matcher)
                            }
                        }
                    }

                    for ruleSet in autoDirectDomainRuleSets {
                        guard let tag = trimmed(ruleSet.tag),
                              let definition = enabledRuleSets[tag] else { continue }
                        if isRuleSetAvailableForCompilation(definition) {
                            usedRuleSets.insert(tag)
                            rules.append([
                                "rule_set": [tag],
                                "action": "route",
                                "server": "dns-direct",
                            ])
                        } else {
                            warnOnce(
                                key: "uncached-ruleset-\(tag)",
                                message: "Rule set '\(tag)' is not cached yet; will activate automatically after background prefetch"
                            )
                        }
                        if let suffixes = geositeTLDSuffixes(forTag: tag) {
                            rules.append([
                                "domain_suffix": suffixes,
                                "action": "route",
                                "server": "dns-direct",
                            ])
                        }
                    }
                }
            }

            let bypassDomains = cleanList(dnsConfig.fakeIPBypassDomains)
            let localBypassDomains = bypassDomains.filter { isLocalLANBypassDomain($0) }
            let remoteBypassDomains = bypassDomains.filter { !isLocalLANBypassDomain($0) }
            if !localBypassDomains.isEmpty {
                rules.append([
                    "domain_suffix": localBypassDomains,
                    "action": "route",
                    "server": "dns-direct",
                ])
            }
            if !remoteBypassDomains.isEmpty {
                rules.append([
                    "domain_suffix": remoteBypassDomains,
                    "action": "route",
                    "server": hasAnyProxy ? "dns-remote" : "dns-direct",
                ])
            }

            if effectiveFakeIP {
                rules.append([
                    "query_type": ["A", "AAAA"],
                    "action": "route",
                    "server": "dns-fakeip",
                    "rewrite_ttl": 1,
                ])
            }

            return [
                "servers": servers,
                "rules": rules,
                "final": hasAnyProxy ? "dns-remote" : "dns-direct",
            ]
        }

        private func makeDNSServerDictionary(
            spec: ParsedDNSServer,
            tag: String,
            detour: String?
        ) -> [String: Any] {
            var dictionary: [String: Any] = [
                "type": spec.type,
                "tag": tag,
            ]
            guard spec.type != "local" else {
                return dictionary
            }

            if let server = spec.server {
                dictionary["server"] = server
            }
            if let port = spec.port {
                dictionary["server_port"] = port
            }
            if spec.type == "https" {
                dictionary["path"] = spec.path ?? "/dns-query"
                var tls: [String: Any] = ["enabled": true]
                if let serverName = spec.tlsServerName {
                    tls["server_name"] = serverName
                }
                tls["alpn"] = ["h2"]
                dictionary["tls"] = tls
            }
            if let detour {
                dictionary["detour"] = detour
            }
            return dictionary
        }

        private func parseDNSServerSpec(_ raw: String, defaultPort: Int) -> ParsedDNSServer? {
            let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !input.isEmpty else {
                return nil
            }

            if input.contains("://") {
                guard let components = URLComponents(string: input),
                      let rawHost = components.host,
                      !rawHost.isEmpty else {
                    return nil
                }
                let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                let scheme = components.scheme?.lowercased() ?? ""
                switch scheme {
                case "https":
                    let port = components.port ?? 443
                    guard (1...65535).contains(port) else {
                        return nil
                    }
                    let path = components.path.isEmpty ? "/dns-query" : components.path
                    return ParsedDNSServer(
                        type: "https",
                        server: host,
                        port: port,
                        path: path,
                        tlsServerName: isIPAddress(host) ? nil : host
                    )
                case "udp":
                    let port = components.port ?? 53
                    guard (1...65535).contains(port) else {
                        return nil
                    }
                    return ParsedDNSServer(
                        type: "udp",
                        server: host,
                        port: port,
                        path: nil,
                        tlsServerName: nil
                    )
                default:
                    return nil
                }
            }

            guard let (host, explicitPort) = parsePlainHostPort(input) else {
                return nil
            }
            let port = explicitPort ?? defaultPort
            guard (1...65535).contains(port) else {
                return nil
            }
            return ParsedDNSServer(
                type: "udp",
                server: host,
                port: port,
                path: nil,
                tlsServerName: nil
            )
        }

        private func parsePlainHostPort(_ input: String) -> (String, Int?)? {
            if input.hasPrefix("[") {
                guard let closing = input.firstIndex(of: "]") else {
                    return nil
                }
                let host = String(input[input.index(after: input.startIndex)..<closing])
                guard !host.isEmpty else {
                    return nil
                }
                let suffix = input[input.index(after: closing)...]
                if suffix.isEmpty {
                    return (host, nil)
                }
                guard suffix.first == ":" else {
                    return nil
                }
                let portText = String(suffix.dropFirst())
                guard let port = Int(portText), (1...65535).contains(port) else {
                    return nil
                }
                return (host, port)
            }

            let colonCount = input.filter { $0 == ":" }.count
            if colonCount >= 2 {
                return (input, nil)
            }
            if colonCount == 1, let separator = input.lastIndex(of: ":") {
                let host = String(input[..<separator])
                let portText = String(input[input.index(after: separator)...])
                guard !host.isEmpty,
                      let port = Int(portText),
                      (1...65535).contains(port) else {
                    return nil
                }
                return (host, port)
            }
            return (input, nil)
        }

        // MARK: Rule Sets

        private func buildRuleSetDictionaries(hasAnyProxy: Bool) -> [[String: Any]] {
            guard !usedRuleSets.isEmpty else {
                return []
            }

            var dictionaries: [[String: Any]] = []
            var emittedTags: Set<String> = []
            for definition in config.ruleSets where definition.enabled {
                let tag = definition.tag.trimmingCharacters(in: .whitespacesAndNewlines)
                guard usedRuleSets.contains(tag),
                      isRuleSetAvailableForCompilation(definition),
                      emittedTags.insert(tag).inserted else {
                    continue
                }

                var dictionary: [String: Any] = [
                    "type": "remote",
                    "tag": tag,
                ]

                if let localFileName = trimmed(definition.localFileName) {
                    dictionary["type"] = "local"
                    let path = joinRuleSetPath(directory: ruleSetsDirectory, fileName: localFileName)
                    dictionary["path"] = path
                    let ext = (path as NSString).pathExtension.lowercased()
                    if ext != "json" {
                        dictionary["format"] = "binary"
                    }
                } else if let cachedLocalPath = existingLocalRuleSetPath(
                    definition: definition
                ) {
                    dictionary["type"] = "local"
                    dictionary["format"] = "binary"
                    dictionary["path"] = cachedLocalPath
                } else {
                    let url = definition.remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !url.isEmpty else {
                        warnings.append("Used rule set '\(tag)' has an empty remote URL; skipping it")
                        continue
                    }
                    dictionary["url"] = url
                    dictionary["download_detour"] = hasAnyProxy ? "vpn-outbound" : "direct"
                    let urlPath = URL(string: url)?.path ?? url
                    let ext = (urlPath as NSString).pathExtension.lowercased()
                    if ext != "srs" && ext != "json" {
                        dictionary["format"] = "binary"
                    }
                }

                dictionaries.append(dictionary)
            }
            return dictionaries
        }

        private func isRuleSetAvailableForCompilation(_ definition: RuleSetDefinition) -> Bool {
            guard skipUncachedRemoteRuleSets else {
                return true
            }
            if trimmed(definition.localFileName) != nil {
                return true
            }
            return existingLocalRuleSetPath(definition: definition) != nil
        }

        private func existingLocalRuleSetPath(
            definition: RuleSetDefinition
        ) -> String? {
            guard let tag = trimmed(definition.tag),
                  let remoteURL = trimmed(definition.remoteURL),
                  let fileName = SingBoxConfigCompiler.cachedRemoteRuleSetFileName(
                      tag: tag,
                      remoteURL: remoteURL
                  ) else {
                return nil
            }
            let path = joinRuleSetPath(
                directory: ruleSetsDirectory,
                fileName: fileName
            )
            guard Self.isValidCachedSRSFile(atPath: path) else {
                return nil
            }
            return path
        }

        private static func isValidCachedSRSFile(atPath path: String) -> Bool {
            guard let handle = FileHandle(forReadingAtPath: path) else {
                return false
            }
            defer { try? handle.close() }
            guard let header = try? handle.read(upToCount: 8),
                  header.count >= 8 else {
                return false
            }
            // sing-box binary SRS header: "SRS" magic (3 bytes) + version (1...3) + zlib header (0x78)
            return header[0] == 0x53
                && header[1] == 0x52
                && header[2] == 0x53
                && (1...3).contains(header[3])
                && header[4] == 0x78
        }

        private func joinRuleSetPath(directory: String, fileName: String) -> String {
            let cleanDirectory = directory.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanFile = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanFile.hasPrefix("/") || cleanDirectory.isEmpty {
                return cleanFile
            }
            let base = cleanDirectory.hasSuffix("/")
                ? String(cleanDirectory.dropLast())
                : cleanDirectory
            return base + "/" + cleanFile
        }

        // MARK: Route Dictionary

        private func buildRouteDictionary(
            rules: [[String: Any]],
            ruleSets: [[String: Any]]
        ) -> [String: Any] {
            let finalTag: String
            switch config.settings.routingMode {
            case .appOnly:
                finalTag = "direct"
            case .global:
                finalTag = "global-proxy"
            case .rule:
                if strictKillSwitchSuppressesDirect {
                    finalTag = "global-proxy"
                } else {
                    finalTag = config.settings.defaultUnmatchedDirect ? "direct" : "global-proxy"
                }
            }

            var route: [String: Any] = [
                "auto_detect_interface": true,
                "default_domain_resolver": "dns-bootstrap",
                "rules": rules,
                "final": finalTag,
            ]
            if !ruleSets.isEmpty {
                route["rule_set"] = ruleSets
            }
            return route
        }

        // MARK: Inbounds / Services / Experimental

        private func buildInbounds() -> [[String: Any]] {
            let settings = config.settings
            var inbounds: [[String: Any]] = []

            if settings.tunnelMode == .tun {
                let interfaceName: String
                if isValidTunInterfaceName(settings.tunInterfaceName) {
                    interfaceName = settings.tunInterfaceName
                } else {
                    warnings.append(
                        "Invalid tunInterfaceName '\(settings.tunInterfaceName)'; falling back to 'utun99'"
                    )
                    interfaceName = "utun99"
                }
                inbounds.append([
                    "type": "tun",
                    "tag": "tun-in",
                    "interface_name": interfaceName,
                    "address": [
                        "172.19.0.1/30",
                        "fdfe:dcba:9876::1/126",
                    ],
                    "auto_route": true,
                    "strict_route": true,
                    "stack": "system",
                    "mtu": 4064,
                    "udp_timeout": "2m",
                ])
            }

            inbounds.append([
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": settings.mixedProxyPort,
            ])
            return inbounds
        }

        private func buildExperimentalDictionary() -> [String: Any] {
            [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(config.settings.clashAPIPort)",
                    "secret": clashAPISecret,
                ],
                "cache_file": [
                    "enabled": true,
                    "path": cacheFilePath,
                    "store_fakeip": effectiveFakeIP,
                ],
            ]
        }

        private func isValidTunInterfaceName(_ name: String) -> Bool {
            guard name.hasPrefix("utun"), name.count > 4 else {
                return false
            }
            return name.dropFirst(4).allSatisfy { character in
                character >= "0" && character <= "9"
            }
        }

        // MARK: Node Builders

        private func buildNode(
            location: NodeLocation,
            tag: String,
            detourTag: String?
        ) -> (kind: NodeKind, dictionary: [String: Any])? {
            let node = location.node
            let context = "node '\(node.name)' in subscription '\(location.subscriptionName)'"

            switch node.proto {
            case .vless:
                return buildVLESS(node: node, tag: tag, detourTag: detourTag, context: context)
            case .vmess:
                return buildVMess(node: node, tag: tag, detourTag: detourTag, context: context)
            case .trojan:
                return buildTrojan(node: node, tag: tag, detourTag: detourTag, context: context)
            case .shadowsocks:
                return buildShadowsocks(node: node, tag: tag, detourTag: detourTag, context: context)
            case .shadowtls:
                return buildShadowTLS(node: node, tag: tag, detourTag: detourTag, context: context)
            case .hysteria2:
                return buildHysteria2(node: node, tag: tag, detourTag: detourTag, context: context)
            case .hysteria:
                return buildHysteria(node: node, tag: tag, detourTag: detourTag, context: context)
            case .tuic:
                return buildTUIC(node: node, tag: tag, detourTag: detourTag, context: context)
            case .anytls:
                return buildAnyTLS(node: node, tag: tag, detourTag: detourTag, context: context)
            case .masque:
                return buildMASQUE(node: node, tag: tag, detourTag: detourTag, context: context)
            case .wireguard, .amneziawg:
                return buildWireGuard(node: node, tag: tag, detourTag: detourTag, context: context)
            case .ssh:
                return buildSSH(node: node, tag: tag, detourTag: detourTag, context: context)
            case .socks:
                return buildSOCKS(node: node, tag: tag, detourTag: detourTag, context: context)
            case .http:
                return buildHTTP(node: node, tag: tag, detourTag: detourTag, context: context)
            case .rawSingBox:
                return buildRawSingBox(node: node, tag: tag, detourTag: detourTag, context: context)
            }
        }

        private func buildVLESS(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }
            guard let uuid = trimmed(node.uuid) else {
                skip(context, "missing VLESS uuid")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "vless",
                "tag": tag,
                "server": server,
                "server_port": node.port,
                "uuid": uuid,
            ]
            if let flow = trimmed(node.flow) {
                outbound["flow"] = flow
            }
            if let packetEncoding = trimmed(node.packetEncoding) {
                outbound["packet_encoding"] = packetEncoding
            }
            if let tls = buildTLS(node.tls, forceEnabled: false, context: context) {
                outbound["tls"] = tls
            }
            if let transport = buildTransport(node.transport, context: context) {
                outbound["transport"] = transport
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildVMess(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }
            guard let uuid = trimmed(node.uuid) else {
                skip(context, "missing VMess uuid")
                return nil
            }

            let allowedSecurity: Set<String> = [
                "auto", "none", "zero", "aes-128-cfb", "aes-128-gcm", "chacha20-poly1305",
            ]
            let requestedSecurity = trimmed(node.method)?.lowercased() ?? "auto"
            let security = allowedSecurity.contains(requestedSecurity) ? requestedSecurity : "auto"
            if !allowedSecurity.contains(requestedSecurity) {
                warnings.append("\(context) has unsupported VMess security '\(requestedSecurity)'; using 'auto'")
            }

            var outbound: [String: Any] = [
                "type": "vmess",
                "tag": tag,
                "server": server,
                "server_port": node.port,
                "uuid": uuid,
                "security": security,
                "alter_id": max(0, node.alterId ?? 0),
            ]
            if let packetEncoding = trimmed(node.packetEncoding)?.lowercased() {
                if packetEncoding == "packetaddr" || packetEncoding == "xudp" {
                    outbound["packet_encoding"] = packetEncoding
                } else {
                    warnings.append(
                        "\(context) has unsupported VMess packet_encoding '\(packetEncoding)'; ignoring it"
                    )
                }
            }
            if let tls = buildTLS(node.tls, forceEnabled: false, context: context) {
                outbound["tls"] = tls
            }
            if let transport = buildTransport(node.transport, context: context) {
                outbound["transport"] = transport
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildTrojan(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }
            guard let password = trimmed(node.password) else {
                skip(context, "missing Trojan password")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "trojan",
                "tag": tag,
                "server": server,
                "server_port": node.port,
                "password": password,
            ]
            if let tls = buildTLS(node.tls, forceEnabled: true, context: context) {
                outbound["tls"] = tls
            }
            if let transport = buildTransport(node.transport, context: context) {
                outbound["transport"] = transport
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildShadowsocks(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }
            guard let method = trimmed(node.method) else {
                skip(context, "missing Shadowsocks method")
                return nil
            }
            let password = trimmed(node.password)
            if password == nil, method.lowercased() != "none" {
                skip(context, "missing Shadowsocks password")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "shadowsocks",
                "tag": tag,
                "server": server,
                "server_port": node.port,
                "method": method,
            ]
            if let password {
                outbound["password"] = password
            }
            if let plugin = trimmed(node.plugin) {
                outbound["plugin"] = plugin
            }
            if let pluginOptions = trimmed(node.pluginOpts) {
                outbound["plugin_opts"] = pluginOptions
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildShadowTLS(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }

            let requestedVersion = node.shadowTLSVersion ?? 3
            let version = (1...3).contains(requestedVersion) ? requestedVersion : 3
            if requestedVersion != version {
                warnings.append("\(context) has invalid ShadowTLS version \(requestedVersion); using 3")
            }

            var outbound: [String: Any] = [
                "type": "shadowtls",
                "tag": tag,
                "server": server,
                "server_port": node.port,
                "version": version,
            ]
            if let password = trimmed(node.password) {
                outbound["password"] = password
            }
            if let tls = buildTLS(node.tls, forceEnabled: true, context: context) {
                outbound["tls"] = tls
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildHysteria2(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "hysteria2",
                "tag": tag,
                "server": server,
                "server_port": node.port,
            ]
            if let password = trimmed(node.password) {
                outbound["password"] = password
            }
            if let upMbps = node.upMbps, upMbps > 0 {
                outbound["up_mbps"] = upMbps
            }
            if let downMbps = node.downMbps, downMbps > 0 {
                outbound["down_mbps"] = downMbps
            }
            if let obfsType = trimmed(node.obfsType)?.lowercased() {
                if obfsType == "salamander" || obfsType == "gecko" {
                    var obfs: [String: Any] = ["type": obfsType]
                    if let obfsPassword = trimmed(node.obfsPassword) {
                        obfs["password"] = obfsPassword
                    }
                    outbound["obfs"] = obfs
                } else {
                    warnings.append("\(context) has unsupported Hysteria2 obfs type '\(obfsType)'; ignoring it")
                }
            }
            if let tls = buildTLS(node.tls, forceEnabled: true, context: context) {
                outbound["tls"] = tls
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildHysteria(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "hysteria",
                "tag": tag,
                "server": server,
                "server_port": node.port,
            ]
            if let auth = trimmed(node.password) {
                outbound["auth_str"] = auth
            }
            if let upMbps = node.upMbps, upMbps > 0 {
                outbound["up_mbps"] = upMbps
            }
            if let downMbps = node.downMbps, downMbps > 0 {
                outbound["down_mbps"] = downMbps
            }
            if let obfsPassword = trimmed(node.obfsPassword) {
                outbound["obfs"] = obfsPassword
            } else if let obfsType = trimmed(node.obfsType), obfsType.lowercased() != "xplus" {
                outbound["obfs"] = obfsType
            }
            if let tls = buildTLS(node.tls, forceEnabled: true, context: context) {
                outbound["tls"] = tls
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildTUIC(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }
            guard let uuid = trimmed(node.uuid), UUID(uuidString: uuid) != nil else {
                skip(context, "missing or invalid TUIC uuid")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "tuic",
                "tag": tag,
                "server": server,
                "server_port": node.port,
                "uuid": uuid,
            ]
            if let password = trimmed(node.password) {
                outbound["password"] = password
            }
            if let congestionControl = trimmed(node.congestionControl)?.lowercased() {
                if ["cubic", "new_reno", "bbr"].contains(congestionControl) {
                    outbound["congestion_control"] = congestionControl
                } else {
                    warnings.append(
                        "\(context) has unsupported TUIC congestion_control '\(congestionControl)'; ignoring it"
                    )
                }
            }
            if let udpRelayMode = trimmed(node.udpRelayMode)?.lowercased() {
                if ["native", "quic"].contains(udpRelayMode) {
                    outbound["udp_relay_mode"] = udpRelayMode
                } else {
                    warnings.append(
                        "\(context) has unsupported TUIC udp_relay_mode '\(udpRelayMode)'; ignoring it"
                    )
                }
            }
            if let tls = buildTLS(node.tls, forceEnabled: true, context: context) {
                outbound["tls"] = tls
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildAnyTLS(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "anytls",
                "tag": tag,
                "server": server,
                "server_port": node.port,
            ]
            if let password = trimmed(node.password) {
                outbound["password"] = password
            }
            if let tls = buildTLS(node.tls, forceEnabled: true, context: context) {
                outbound["tls"] = tls
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildMASQUE(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }

            let rawDictionary = parseJSONObject(node.rawSingBoxJSON) ?? [:]
            let normalized = Self.normalizedKeyDictionary(rawDictionary)

            var profile = Self.stringValue(normalized["profile"])?.lowercased()
            let rawVHTTP = Self.stringValue(normalized["vhttp"])?.lowercased()
            let rawNetwork = Self.stringValue(normalized["network"])?.lowercased()
            var vhttpValue: String?
            if let rawVHTTP {
                vhttpValue = rawVHTTP
            } else if let rawNetwork, ["h3", "h2", "auto"].contains(rawNetwork) {
                vhttpValue = rawNetwork
            } else {
                vhttpValue = nil
            }
            if let candidate = vhttpValue, !["h3", "h2", "auto"].contains(candidate) {
                warnings.append("\(context) has unsupported MASQUE vhttp '\(candidate)'; ignoring it")
                vhttpValue = nil
            }
            let privateKey = trimmed(Self.stringValue(normalized["privatekey"]))
                ?? trimmed(node.privateKey)
            let publicKey = trimmed(Self.stringValue(normalized["publickey"]))
            let ip = trimmed(Self.stringValue(normalized["ip"]))
            let ipv6 = trimmed(Self.stringValue(normalized["ipv6"]))
            let uri = trimmed(Self.stringValue(normalized["uri"]))
            let mtu = Self.intValue(normalized["mtu"])
            let rawSNI = trimmed(Self.stringValue(normalized["sni"]))
            let rawSkipVerify = Self.boolValue(normalized["skipcertverify"]) ?? false

            if profile == nil {
                if uri != nil {
                    profile = "standard"
                } else if privateKey != nil && publicKey != nil {
                    profile = "cloudflare"
                }
            }
            guard let resolvedProfile = profile,
                  resolvedProfile == "standard" || resolvedProfile == "cloudflare" else {
                skip(context, "MASQUE profile is missing or unsupported")
                return nil
            }
            if resolvedProfile == "standard", uri == nil {
                skip(context, "MASQUE standard profile requires uri")
                return nil
            }
            if resolvedProfile == "cloudflare", privateKey == nil || publicKey == nil {
                skip(context, "MASQUE cloudflare profile requires private_key and public_key")
                return nil
            }
            guard ip != nil || ipv6 != nil else {
                skip(context, "MASQUE requires at least one of ip/ipv6")
                return nil
            }

            var tlsDictionary: [String: Any] = ["enabled": true]
            if let tls = buildTLS(node.tls, forceEnabled: true, context: context) {
                tlsDictionary = tls
            } else if let rawTLS = Self.rawDictionary(rawDictionary["tls"]) {
                let normalizedTLS = Self.normalizedKeyDictionary(rawTLS)
                if let serverName = Self.stringValue(normalizedTLS["servername"])
                    ?? Self.stringValue(normalizedTLS["sni"]),
                   trimmed(serverName) != nil {
                    tlsDictionary["server_name"] = serverName
                }
                if Self.boolValue(normalizedTLS["insecure"]) == true
                    || Self.boolValue(normalizedTLS["skipcertverify"]) == true {
                    tlsDictionary["insecure"] = true
                }
                if Self.boolValue(normalizedTLS["disablesni"]) == true {
                    tlsDictionary["disable_sni"] = true
                }
                if let alpn = Self.stringArray(normalizedTLS["alpn"]) {
                    tlsDictionary["alpn"] = alpn
                }
            }
            if tlsDictionary["server_name"] == nil, let rawSNI {
                tlsDictionary["server_name"] = rawSNI
            }
            if rawSkipVerify {
                tlsDictionary["insecure"] = true
            }

            var outbound: [String: Any] = [
                "type": "masque",
                "tag": tag,
                "server": server,
                "server_port": node.port,
                "profile": resolvedProfile,
                "ip": ip ?? ipv6 ?? "",
                "tls": tlsDictionary,
            ]
            if ip == nil {
                outbound.removeValue(forKey: "ip")
            }
            if let ipv6 {
                outbound["ipv6"] = ipv6
            }
            if let vhttpValue {
                outbound["vhttp"] = vhttpValue
            }
            if let uri {
                outbound["uri"] = uri
            }
            if let mtu, mtu > 0 {
                outbound["mtu"] = mtu
            }
            if let privateKey {
                outbound["private_key"] = privateKey
            }
            if let publicKey {
                outbound["public_key"] = publicKey
            }
            if let idleTimeout = normalized["idletimeout"],
               Self.isStringOrNumber(idleTimeout) {
                outbound["idle_timeout"] = idleTimeout
            }
            if let keepAlive = normalized["keepaliveperiod"],
               Self.isStringOrNumber(keepAlive) {
                outbound["keep_alive_period"] = keepAlive
            }
            if let networkList = Self.stringArray(normalized["networklist"]) {
                outbound["network_list"] = networkList
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildSSH(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "ssh",
                "tag": tag,
                "server": server,
                "server_port": node.port,
            ]
            if let user = trimmed(node.username) {
                outbound["user"] = user
            }
            if let password = trimmed(node.password) {
                outbound["password"] = password
            }
            if let privateKey = trimmed(node.privateKey) {
                outbound["private_key"] = privateKey
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildSOCKS(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }
            if node.tls?.enabled == true {
                warnings.append("\(context) has TLS configured, but sing-box SOCKS outbound does not support TLS; ignoring it")
            }

            var outbound: [String: Any] = [
                "type": "socks",
                "tag": tag,
                "server": server,
                "server_port": node.port,
                "version": "5",
            ]
            if let username = trimmed(node.username) {
                outbound["username"] = username
            }
            if let password = trimmed(node.password) {
                outbound["password"] = password
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildHTTP(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }

            var outbound: [String: Any] = [
                "type": "http",
                "tag": tag,
                "server": server,
                "server_port": node.port,
            ]
            if let username = trimmed(node.username) {
                outbound["username"] = username
            }
            if let password = trimmed(node.password) {
                outbound["password"] = password
            }
            if let tls = buildTLS(node.tls, forceEnabled: false, context: context) {
                outbound["tls"] = tls
            }
            applyDetour(detourTag, to: &outbound)
            return (.outbound, outbound)
        }

        private func buildWireGuard(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard let server = trimmed(node.server), validPort(node.port) else {
                skip(context, "missing or invalid server/port")
                return nil
            }
            guard let wireGuard = node.wireGuard else {
                skip(context, "missing WireGuard configuration")
                return nil
            }
            guard let privateKey = trimmed(wireGuard.privateKey),
                  let peerPublicKey = trimmed(wireGuard.peerPublicKey) else {
                skip(context, "missing WireGuard keys")
                return nil
            }
            let addresses = cleanList(wireGuard.localAddresses)
            guard !addresses.isEmpty else {
                skip(context, "missing WireGuard local addresses")
                return nil
            }

            var endpoint: [String: Any] = [
                "type": "wireguard",
                "tag": tag,
                "system": false,
                "address": addresses,
                "private_key": privateKey,
            ]
            if let mtu = wireGuard.mtu, mtu > 0 {
                endpoint["mtu"] = mtu
            } else if (wireGuard.s4 ?? 0) > 0 {
                endpoint["mtu"] = 1280
            }

            var peer: [String: Any] = [
                "address": server,
                "port": node.port,
                "public_key": peerPublicKey,
                "allowed_ips": [
                    "0.0.0.0/0",
                    "::/0",
                ],
            ]
            if let preSharedKey = trimmed(wireGuard.preSharedKey) {
                peer["pre_shared_key"] = preSharedKey
            }
            if let reserved = wireGuard.reserved {
                if reserved.count == 3, reserved.allSatisfy({ (0...255).contains($0) }) {
                    peer["reserved"] = reserved
                } else {
                    warnings.append("\(context) has invalid WireGuard reserved bytes; expected exactly 3 bytes")
                }
            }
            endpoint["peers"] = [peer]

            if let value = wireGuard.jc, value >= 0 {
                endpoint["jc"] = value
            }
            if let value = wireGuard.jmin, value >= 0 {
                endpoint["jmin"] = value
            }
            if let value = wireGuard.jmax, value >= 0 {
                endpoint["jmax"] = value
            }
            if let value = wireGuard.s1, value >= 0 {
                endpoint["s1"] = value
            }
            if let value = wireGuard.s2, value >= 0 {
                endpoint["s2"] = value
            }
            if let value = wireGuard.s3, value >= 0 {
                endpoint["s3"] = value
            }
            if let value = wireGuard.s4, value >= 0 {
                endpoint["s4"] = value
            }
            if let value = trimmed(wireGuard.h1) {
                endpoint["h1"] = value
            }
            if let value = trimmed(wireGuard.h2) {
                endpoint["h2"] = value
            }
            if let value = trimmed(wireGuard.h3) {
                endpoint["h3"] = value
            }
            if let value = trimmed(wireGuard.h4) {
                endpoint["h4"] = value
            }
            if let value = wireGuard.i1 {
                endpoint["i1"] = value
            }
            if let value = wireGuard.i2 {
                endpoint["i2"] = value
            }
            if let value = wireGuard.i3 {
                endpoint["i3"] = value
            }
            if let value = wireGuard.i4 {
                endpoint["i4"] = value
            }
            if let value = wireGuard.i5 {
                endpoint["i5"] = value
            }

            applyDetour(detourTag, to: &endpoint)
            return (.endpoint, endpoint)
        }

        private func buildRawSingBox(
            node: ServerNode,
            tag: String,
            detourTag: String?,
            context: String
        ) -> (NodeKind, [String: Any])? {
            guard var dictionary = parseJSONObject(node.rawSingBoxJSON) else {
                skip(context, "rawSingBoxJSON is missing or is not a JSON object")
                return nil
            }
            guard let type = Self.stringValue(dictionary["type"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !type.isEmpty else {
                skip(context, "rawSingBoxJSON is missing outbound/endpoint type")
                return nil
            }

            var normalizedType = type
            if type.lowercased() == "amneziawg" {
                normalizedType = "wireguard"
                dictionary["type"] = normalizedType
            }
            dictionary["tag"] = tag

            let typeLower = normalizedType.lowercased()
            if let detourTag,
               !["direct", "selector", "urltest", "block", "dns"].contains(typeLower) {
                dictionary["detour"] = detourTag
            }
            return (typeLower == "wireguard" ? .endpoint : .outbound, dictionary)
        }

        // MARK: TLS / Transport

        private func buildTLS(
            _ tlsConfig: TLSConfig?,
            forceEnabled: Bool,
            context: String
        ) -> [String: Any]? {
            guard let tlsConfig else {
                return forceEnabled ? ["enabled": true] : nil
            }
            let realityKey = trimmed(tlsConfig.realityPublicKey)
            let enabled = forceEnabled || tlsConfig.enabled || realityKey != nil
            guard enabled else {
                return nil
            }

            var tls: [String: Any] = ["enabled": true]
            if let serverName = trimmed(tlsConfig.serverName) {
                tls["server_name"] = serverName
            }
            if tlsConfig.insecure {
                tls["insecure"] = true
            }
            let alpn = cleanList(tlsConfig.alpn ?? [])
            if !alpn.isEmpty {
                tls["alpn"] = alpn
            }

            if let realityKey {
                let fingerprint = XrayJSONParser.normalizeFingerprint(trimmed(tlsConfig.fingerprint)) ?? "chrome"
                tls["utls"] = [
                    "enabled": true,
                    "fingerprint": fingerprint,
                ]
                var reality: [String: Any] = [
                    "enabled": true,
                    "public_key": realityKey,
                ]
                if let shortID = trimmed(tlsConfig.realityShortID) {
                    reality["short_id"] = shortID
                }
                if let pq = trimmed(tlsConfig.realityMLKEM768) {
                    reality["key_share"] = pq.lowercased() == "classical" ? "classical" : "hybrid"
                }
                tls["reality"] = reality
            } else if let fingerprint = XrayJSONParser.normalizeFingerprint(trimmed(tlsConfig.fingerprint)) {
                tls["utls"] = [
                    "enabled": true,
                    "fingerprint": fingerprint,
                ]
            }

            return tls
        }

        private func buildTransport(
            _ transport: TransportConfig?,
            context: String
        ) -> [String: Any]? {
            guard let transport else {
                return nil
            }
            let rawType = trimmed(transport.type)?.lowercased() ?? "tcp"
            let type: String
            switch rawType {
            case "tcp", "raw", "none", "":
                return nil
            case "ws", "websocket":
                type = "ws"
            case "grpc", "gun":
                type = "grpc"
            case "http", "h2", "http2":
                type = "http"
            case "httpupgrade", "http-upgrade", "http_upgrade":
                type = "httpupgrade"
            case "xhttp", "splithttp", "split-http", "split_http":
                type = "xhttp"
            case "quic":
                type = "quic"
            default:
                warnings.append("\(context) has unsupported transport type '\(rawType)'; omitting transport")
                return nil
            }

            var result: [String: Any] = ["type": type]
            switch type {
            case "ws":
                if let path = trimmed(transport.path) {
                    result["path"] = path
                }
                var headers = cleanHeaders(transport.headers)
                if let host = trimmed(transport.host),
                   !headers.keys.contains(where: { $0.lowercased() == "host" }) {
                    headers["Host"] = host
                }
                if !headers.isEmpty {
                    result["headers"] = headers
                }
            case "grpc":
                if let serviceName = trimmed(transport.serviceName) {
                    result["service_name"] = serviceName
                }
            case "http":
                if let host = trimmed(transport.host) {
                    result["host"] = host
                }
                if let path = trimmed(transport.path) {
                    result["path"] = path
                }
                let headers = cleanHeaders(transport.headers)
                if !headers.isEmpty {
                    result["headers"] = headers
                }
            case "httpupgrade":
                if let host = trimmed(transport.host) {
                    result["host"] = host
                }
                if let path = trimmed(transport.path) {
                    result["path"] = path
                }
                let headers = cleanHeaders(transport.headers)
                if !headers.isEmpty {
                    result["headers"] = headers
                }
            case "quic":
                break
            case "xhttp":
                var extraFields = parseXHTTPExtra(transport.xhttpExtraJSON, context: context)
                let extraHeaders = cleanHeaders(extraFields["headers"] as? [String: String])
                extraFields.removeValue(forKey: "headers")
                for (key, value) in extraFields where key != "type" {
                    result[key] = value
                }

                if let host = trimmed(transport.host) {
                    result["host"] = host
                }
                if let path = trimmed(transport.path) {
                    result["path"] = path
                }
                if let mode = trimmed(transport.xhttpMode) {
                    result["mode"] = mode
                }
                if let rawMode = result["mode"] {
                    if let mode = rawMode as? String {
                        let normalizedMode = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if ["auto", "packet-up", "stream-up", "stream-one"].contains(normalizedMode) {
                            result["mode"] = normalizedMode
                        } else {
                            warnings.append(
                                "\(context) has unsupported XHTTP mode '\(mode)'; ignoring it"
                            )
                            result.removeValue(forKey: "mode")
                        }
                    } else {
                        warnings.append("\(context) has invalid XHTTP mode value; ignoring it")
                        result.removeValue(forKey: "mode")
                    }
                }
                var headers = extraHeaders
                for (key, value) in cleanHeaders(transport.headers) {
                    headers[key] = value
                }
                if !headers.isEmpty {
                    result["headers"] = headers
                }
            default:
                break
            }
            return result
        }

        private func parseXHTTPExtra(_ rawJSON: String?, context: String) -> [String: Any] {
            guard let rawJSON = trimmed(rawJSON) else {
                return [:]
            }
            guard let object = parseJSONObject(rawJSON) else {
                warnings.append("\(context) has invalid xhttpExtraJSON; ignoring it")
                return [:]
            }

            var source = object
            if let nested = Self.rawDictionary(object["extra"]) {
                source = nested
            }

            var result: [String: Any] = [:]
            for (rawKey, value) in source {
                let normalizedKey = Self.normalizedLookupKey(rawKey)
                guard let canonical = Self.xhttpFieldMap[normalizedKey] else {
                    warnings.append("\(context) has unsupported XHTTP extra field '\(rawKey)'; ignoring it")
                    continue
                }
                if canonical == "headers" {
                    if let headers = Self.stringDictionary(value) {
                        result["headers"] = headers
                    }
                    continue
                }
                if canonical == "xmux" {
                    guard let xmuxRaw = Self.rawDictionary(value) else {
                        warnings.append("\(context) has invalid XHTTP xmux object; ignoring it")
                        continue
                    }
                    var xmux: [String: Any] = [:]
                    for (xmuxKey, xmuxValue) in xmuxRaw {
                        if let mapped = Self.xhttpXMUXFieldMap[Self.normalizedLookupKey(xmuxKey)],
                           Self.isValidJSONScalarOrArray(xmuxValue) {
                            xmux[mapped] = xmuxValue
                        } else {
                            warnings.append(
                                "\(context) has unsupported XHTTP xmux field '\(xmuxKey)'; ignoring it"
                            )
                        }
                    }
                    if !xmux.isEmpty {
                        result["xmux"] = xmux
                    }
                    continue
                }
                if value is NSNull {
                    continue
                }
                guard Self.isValidJSONScalarOrArray(value) else {
                    warnings.append("\(context) has invalid XHTTP extra value for '\(rawKey)'; ignoring it")
                    continue
                }
                result[canonical] = value
            }
            return result
        }

        private func cleanHeaders(_ headers: [String: String]?) -> [String: String] {
            guard let headers else {
                return [:]
            }
            var result: [String: String] = [:]
            for (key, value) in headers {
                let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanKey.isEmpty else {
                    continue
                }
                if !result.keys.contains(where: { $0.caseInsensitiveCompare(cleanKey) == .orderedSame }) {
                    result[cleanKey] = value
                }
            }
            return result
        }

        private func applyDetour(_ detourTag: String?, to dictionary: inout [String: Any]) {
            if let detourTag {
                dictionary["detour"] = detourTag
            }
        }

        private func skip(_ context: String, _ reason: String) {
            warnings.append("Skipping \(context): \(reason)")
        }

        private func validPort(_ port: Int) -> Bool {
            (1...65535).contains(port)
        }

        @discardableResult
        private func cleanList(_ values: [String]) -> [String] {
            var result: [String] = []
            for value in values {
                guard let clean = trimmed(value), !result.contains(clean) else {
                    continue
                }
                result.append(clean)
            }
            return result
        }

        private func parsePortRange(_ value: String) -> String? {
            guard let separator = value.firstIndex(where: { $0 == ":" || $0 == "-" }) else {
                return nil
            }
            let left = value[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
            let right = value[value.index(after: separator)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !(left.isEmpty && right.isEmpty) else {
                return nil
            }
            if left.isEmpty || right.isEmpty, value[separator] != ":" {
                return nil
            }
            let low: Int
            let high: Int
            if left.isEmpty {
                low = 0
            } else if let parsed = Int(left) {
                low = parsed
            } else {
                return nil
            }
            if right.isEmpty {
                high = 65535
            } else if let parsed = Int(right) {
                high = parsed
            } else {
                return nil
            }
            guard (0...65535).contains(low),
                  (0...65535).contains(high),
                  low <= high else {
                return nil
            }
            // sing-box port_range uses the "start:end" syntax.
            return "\(low):\(high)"
        }

        // MARK: JSON Helpers

        private func parseJSONObject(_ rawJSON: String?) -> [String: Any]? {
            guard let rawJSON = trimmed(rawJSON),
                  let data = rawJSON.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: []),
                  let dictionary = object as? [String: Any] else {
                return nil
            }
            return dictionary
        }

        private func trimmed(_ value: String?) -> String? {
            Self.nonEmpty(value)
        }

        // MARK: Static Helpers

        private static func shortSubscriptionID(_ id: UUID) -> String {
            let compact = id.uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            return String(compact.prefix(8))
        }

        private static func nonEmpty(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else {
                return nil
            }
            return value
        }

        private static func fnv1a64Hex(_ value: String) -> String {
            var hash: UInt64 = 14_695_981_039_346_656_037
            for byte in value.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1_099_511_628_211
            }
            let hex = String(hash, radix: 16)
            return String(repeating: "0", count: max(0, 16 - hex.count)) + hex
        }

        private func escapeRegex(_ value: String) -> String {
            let special: Set<Character> = [
                ".", "^", "$", "*", "+", "?", "(", ")", "[", "]", "{", "}", "\\", "|",
            ]
            var result = ""
            result.reserveCapacity(value.count)
            for character in value {
                if special.contains(character) {
                    result.append("\\")
                }
                result.append(character)
            }
            return result
        }

        private func isIPAddress(_ host: String) -> Bool {
            if host.contains(":") {
                return true
            }
            let parts = host.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 4 else {
                return false
            }
            return parts.allSatisfy { part in
                guard let value = Int(part), (0...255).contains(value) else {
                    return false
                }
                return String(value) == String(part)
            }
        }

        private static func normalizedLookupKey(_ key: String) -> String {
            String(key.lowercased().filter { $0.isLetter || $0.isNumber })
        }

        private static func normalizedKeyDictionary(_ dictionary: [String: Any]) -> [String: Any] {
            var normalized: [String: Any] = [:]
            for (key, value) in dictionary {
                let lookup = normalizedLookupKey(key)
                if normalized[lookup] == nil {
                    normalized[lookup] = value
                }
            }
            return normalized
        }

        private static func rawDictionary(_ value: Any?) -> [String: Any]? {
            if let dictionary = value as? [String: Any] {
                return dictionary
            }
            if let dictionary = value as? [AnyHashable: Any] {
                var converted: [String: Any] = [:]
                for (key, item) in dictionary {
                    converted[String(describing: key)] = item
                }
                return converted
            }
            return nil
        }

        private static func stringValue(_ value: Any?) -> String? {
            guard let value else {
                return nil
            }
            if let string = value as? String {
                return string
            }
            return nil
        }

        private static func intValue(_ value: Any?) -> Int? {
            guard let value else {
                return nil
            }
            if let number = value as? NSNumber {
                return number.intValue
            }
            if let value = value as? Int {
                return value
            }
            if let string = value as? String {
                return Int(string.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return nil
        }

        private static func boolValue(_ value: Any?) -> Bool? {
            guard let value else {
                return nil
            }
            if let number = value as? NSNumber {
                return number.boolValue
            }
            if let value = value as? Bool {
                return value
            }
            if let string = value as? String {
                switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "true", "1", "yes", "on":
                    return true
                case "false", "0", "no", "off":
                    return false
                default:
                    return nil
                }
            }
            return nil
        }

        private static func stringArray(_ value: Any?) -> [String]? {
            guard let value else {
                return nil
            }
            if let string = value as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : [trimmed]
            }
            if let array = value as? [Any] {
                let strings = array.compactMap { stringValue($0) }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                return strings.isEmpty ? nil : strings
            }
            return nil
        }

        private static func stringDictionary(_ value: Any?) -> [String: String]? {
            guard let dictionary = rawDictionary(value) else {
                return nil
            }
            var result: [String: String] = [:]
            for (key, item) in dictionary {
                if let string = stringValue(item) {
                    result[key] = string
                } else if let number = item as? NSNumber {
                    result[key] = number.stringValue
                }
            }
            return result.isEmpty ? nil : result
        }

        private static func isStringOrNumber(_ value: Any) -> Bool {
            value is String || value is NSNumber
        }

        private static func isValidJSONScalarOrArray(_ value: Any) -> Bool {
            if value is String || value is NSNumber || value is Bool {
                return true
            }
            if let array = value as? [Any] {
                return array.allSatisfy { $0 is String || $0 is NSNumber || $0 is Bool }
            }
            return false
        }

        private static let xhttpFieldMap: [String: String] = [
            "host": "host",
            "path": "path",
            "mode": "mode",
            "headers": "headers",
            "xpaddingbytes": "x_padding_bytes",
            "xmux": "xmux",
            "noggrpcheader": "no_grpc_header",
            "sessionplacement": "session_placement",
            "sessionkey": "session_key",
            "seqplacement": "seq_placement",
            "seqkey": "seq_key",
            "sessiontable": "session_table",
            "sessionlength": "session_length",
            "uplinkdataplacement": "uplink_data_placement",
            "uplinkdatakey": "uplink_data_key",
            "uplinkchunksize": "uplink_chunk_size",
            "uplinkhttpmethod": "uplink_http_method",
            "xpaddingobfsmode": "x_padding_obfs_mode",
            "xpaddingkey": "x_padding_key",
            "xpaddingheader": "x_padding_header",
            "xpaddingplacement": "x_padding_placement",
            "xpaddingmethod": "x_padding_method",
            "scmaxeachpostbytes": "sc_max_each_post_bytes",
            "scminpostsintervalms": "sc_min_posts_interval_ms",
            "scmaxconcurrentposts": "sc_max_concurrent_posts",
            "servermaxheaderbytes": "server_max_header_bytes",
            "nossheader": "no_sse_header",
            "scmaxbufferedposts": "sc_max_buffered_posts",
            "scstreamupserversecs": "sc_stream_up_server_secs",
        ]

        private static let xhttpXMUXFieldMap: [String: String] = [
            "maxconcurrency": "max_concurrency",
            "maxconnections": "max_connections",
            "cmaxreusetimes": "c_max_reuse_times",
            "hmaxrequesttimes": "h_max_request_times",
            "hmaxreusablesecs": "h_max_reusable_secs",
            "hkeepaliveperiod": "h_keep_alive_period",
        ]
    }
}
