import Foundation

// MARK: - Response Headers

public struct SubscriptionResponseHeaders: Codable, Hashable, Sendable {
    public var userInfo: SubscriptionUserInfo?
    public var profileTitle: String?
    public var contentDisposition: String?
    public var contentDispositionFilename: String?
    public var updateIntervalHours: Int?
    public var webPageURL: String?
    public var supportURL: String?
    public var announce: String?
    public var hwidStatus: HWIDResponseStatus?

    public var filename: String? {
        contentDispositionFilename
    }

    public init(
        userInfo: SubscriptionUserInfo? = nil,
        profileTitle: String? = nil,
        contentDisposition: String? = nil,
        contentDispositionFilename: String? = nil,
        updateIntervalHours: Int? = nil,
        webPageURL: String? = nil,
        supportURL: String? = nil,
        announce: String? = nil,
        hwidStatus: HWIDResponseStatus? = nil
    ) {
        self.userInfo = userInfo
        self.profileTitle = profileTitle
        self.contentDisposition = contentDisposition
        self.contentDispositionFilename = contentDispositionFilename
        self.updateIntervalHours = updateIntervalHours
        self.webPageURL = webPageURL
        self.supportURL = supportURL
        self.announce = announce
        self.hwidStatus = hwidStatus
    }
}

public enum SubscriptionResponseHeaderParser {
    public static func parse(headers: [String: String]) -> SubscriptionResponseHeaders {
        var normalized: [String: String] = [:]
        for (key, value) in headers {
            normalized[key.lowercased()] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return parse(normalizedHeaders: normalized)
    }

    public static func parse(allHeaderFields: [AnyHashable: Any]) -> SubscriptionResponseHeaders {
        var normalized: [String: String] = [:]
        for (key, value) in allHeaderFields {
            let keyString = (key as? String) ?? String(describing: key)
            let valueString: String
            if let string = value as? String {
                valueString = string
            } else {
                valueString = String(describing: value)
            }
            normalized[keyString.lowercased()] = valueString
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return parse(normalizedHeaders: normalized)
    }

    public static func parse(_ response: HTTPURLResponse) -> SubscriptionResponseHeaders {
        parse(allHeaderFields: response.allHeaderFields)
    }

    private static func parse(normalizedHeaders: [String: String]) -> SubscriptionResponseHeaders {
        let userInfo = normalizedHeaders["subscription-userinfo"].flatMap(parseUserInfo)
        let profileTitle = normalizedHeaders["profile-title"].flatMap(decodeTextHeader)
        let contentDisposition = ParsingSupport.nonEmpty(
            normalizedHeaders["content-disposition"]
        )
        let filename = contentDisposition.flatMap(parseContentDispositionFilename)
        let updateInterval = normalizedHeaders["profile-update-interval"].flatMap(
            parseUpdateInterval
        )
        let webPageURL = ParsingSupport.nonEmpty(normalizedHeaders["profile-web-page-url"])
        let supportURL = ParsingSupport.nonEmpty(normalizedHeaders["support-url"])
        let announce = normalizedHeaders["announce"].flatMap(decodeTextHeader)

        let hwidStatus = parseHWIDStatus(normalizedHeaders)

        return SubscriptionResponseHeaders(
            userInfo: userInfo,
            profileTitle: profileTitle,
            contentDisposition: contentDisposition,
            contentDispositionFilename: filename,
            updateIntervalHours: updateInterval,
            webPageURL: webPageURL,
            supportURL: supportURL,
            announce: announce,
            hwidStatus: hwidStatus
        )
    }

    private static func parseUserInfo(_ raw: String) -> SubscriptionUserInfo? {
        var upload: Int64? = nil
        var download: Int64? = nil
        var total: Int64? = nil
        var expire: TimeInterval? = nil

        let components = raw.split(whereSeparator: { $0 == ";" || $0 == "," })
        for component in components {
            guard let equalsIndex = component.firstIndex(of: "=") else { continue }
            let key = component[..<equalsIndex]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let value = component[component.index(after: equalsIndex)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard !value.isEmpty else { continue }

            switch key {
            case "upload":
                upload = Int64(value)
            case "download":
                download = Int64(value)
            case "total":
                total = Int64(value)
            case "expire":
                expire = TimeInterval(value)
            default:
                continue
            }
        }

        guard upload != nil || download != nil || total != nil || expire != nil else {
            return nil
        }
        return SubscriptionUserInfo(
            uploadBytes: upload,
            downloadBytes: download,
            totalBytes: total,
            expireTimestamp: expire
        )
    }

    private static func parseHWIDStatus(_ headers: [String: String]) -> HWIDResponseStatus? {
        let activeRaw = headers["x-hwid-active"]
        let limitRaw = headers["x-hwid-limit"]
        let maxReachedRaw = headers["x-hwid-max-devices-reached"]
        let notSupportedRaw = headers["x-hwid-not-supported"]

        let active = activeRaw.flatMap { parseBooleanHeader($0, emptyMeansTrue: false) }
        let limit = ParsingSupport.nonEmpty(limitRaw)
            .map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
            .flatMap(Int.init)
        let maxReached = maxReachedRaw.flatMap {
            parseBooleanHeader($0, emptyMeansTrue: true)
        }
        let notSupported = notSupportedRaw.flatMap {
            parseBooleanHeader($0, emptyMeansTrue: true)
        }

        guard activeRaw != nil || limitRaw != nil || maxReachedRaw != nil || notSupportedRaw != nil else {
            return nil
        }
        return HWIDResponseStatus(
            active: active,
            limit: limit,
            maxDevicesReached: maxReached ?? false,
            notSupported: notSupported ?? false
        )
    }

    private static func parseBooleanHeader(
        _ raw: String,
        emptyMeansTrue: Bool
    ) -> Bool? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            return emptyMeansTrue ? true : nil
        }
        if let parsed = ParsingSupport.parseBool(value) {
            return parsed
        }
        switch value.lowercased() {
        case "active", "enabled":
            return true
        case "inactive", "unsupported":
            return false
        default:
            return emptyMeansTrue ? true : nil
        }
    }

    private static func decodeTextHeader(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("base64:") {
            let payload = String(trimmed.dropFirst("base64:".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let decodedData = Base64Support.decode(payload)
                ?? Base64Support.decode(ParsingSupport.percentDecode(payload))
            guard let decodedData,
                  let decoded = String(data: decodedData, encoding: .utf8) else {
                return nil
            }
            let result = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            return result.isEmpty ? nil : result
        }
        return trimmed
    }

    private static func parseUpdateInterval(_ raw: String) -> Int? {
        let compact = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
        guard !compact.isEmpty else { return nil }

        let digits = compact.prefix(while: { $0.isNumber })
        guard let value = Int(digits) else { return nil }
        if compact.hasSuffix("m") || compact.contains("min") {
            return max(1, Int(ceil(Double(value) / 60.0)))
        }
        return value
    }

    private static func parseContentDispositionFilename(_ raw: String) -> String? {
        let parameters = splitHeaderParameters(raw)
        var plainFilename: String? = nil
        var extendedFilename: String? = nil

        for parameter in parameters {
            guard let equalsIndex = parameter.firstIndex(of: "=") else { continue }
            let name = parameter[..<equalsIndex]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            var value = parameter[parameter.index(after: equalsIndex)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value.removeFirst()
                value.removeLast()
                value = value
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
            if value.isEmpty { continue }

            switch name {
            case "filename*":
                extendedFilename = decodeExtendedParameter(value)
            case "filename":
                plainFilename = value
            default:
                continue
            }
        }
        return extendedFilename ?? plainFilename
    }

    private static func decodeExtendedParameter(_ value: String) -> String? {
        let parts = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
        let encoded: String
        if parts.count == 3 {
            encoded = String(parts[2])
        } else {
            encoded = value
        }
        let decoded = ParsingSupport.percentDecode(encoded)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    private static func splitHeaderParameters(_ raw: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var escaping = false

        for character in raw {
            if escaping {
                current.append(character)
                escaping = false
                continue
            }
            if character == "\\", inQuotes {
                escaping = true
                current.append(character)
                continue
            }
            if character == "\"" {
                inQuotes.toggle()
                current.append(character)
                continue
            }
            if character == ";", !inQuotes {
                result.append(current)
                current = ""
                continue
            }
            current.append(character)
        }
        result.append(current)
        return result
    }
}

// MARK: - Fetch Result & Fetcher

public struct SubscriptionFetchResult: Equatable, Sendable {
    public var nodes: [ServerNode]
    public var infoNotices: [String]
    public var responseHeaders: SubscriptionResponseHeaders
    public var error: String?
    public var httpStatusCode: Int?
    public var rawText: String?
    public var fetchedAt: Date

    public var isSuccess: Bool {
        error == nil
            && !nodes.isEmpty
            && responseHeaders.hwidStatus?.maxDevicesReached != true
    }

    public init(
        nodes: [ServerNode] = [],
        infoNotices: [String] = [],
        responseHeaders: SubscriptionResponseHeaders = SubscriptionResponseHeaders(),
        error: String? = nil,
        httpStatusCode: Int? = nil,
        rawText: String? = nil,
        fetchedAt: Date = Date()
    ) {
        self.nodes = nodes
        self.infoNotices = infoNotices
        self.responseHeaders = responseHeaders
        self.error = error
        self.httpStatusCode = httpStatusCode
        self.rawText = rawText
        self.fetchedAt = fetchedAt
    }
}

public struct SubscriptionFetcher: Sendable {
    public static let shared = SubscriptionFetcher()

    public let hwidProvider: HWIDProvider
    public let timeout: TimeInterval
    private let session: URLSession

    public init(
        hwidProvider: HWIDProvider = .shared,
        timeout: TimeInterval = 30,
        session: URLSession = .shared
    ) {
        self.hwidProvider = hwidProvider
        self.timeout = timeout
        self.session = session
    }

    public func fetch(
        subscription: Subscription,
        settings: AppSettings
    ) async -> SubscriptionFetchResult {
        guard let rawURL = ParsingSupport.nonEmpty(subscription.url),
              let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return SubscriptionFetchResult(
                error: "Invalid subscription URL",
                fetchedAt: Date()
            )
        }
        return await fetch(url: url, subscription: subscription, settings: settings)
    }

    public func fetch(
        url: URL,
        subscription: Subscription,
        settings: AppSettings
    ) async -> SubscriptionFetchResult {
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.httpMethod = "GET"
        for (name, value) in hwidProvider.requestHeaders(for: subscription, settings: settings) {
            request.setValue(value, forHTTPHeaderField: name)
        }

        do {
            let (data, response) = try await session.data(for: request)
            let fetchedAt = Date()
            guard let httpResponse = response as? HTTPURLResponse else {
                return SubscriptionFetchResult(
                    error: "Invalid HTTP response",
                    rawText: decodeBody(data, response: nil),
                    fetchedAt: fetchedAt
                )
            }

            let headers = SubscriptionResponseHeaderParser.parse(httpResponse)
            let rawText = decodeBody(data, response: httpResponse)
            let parsed = SubscriptionParser.parse(
                rawText: rawText,
                defaultNamePrefix: subscription.name
            )
            let status = httpResponse.statusCode

            if !(200...299).contains(status) {
                return SubscriptionFetchResult(
                    nodes: [],
                    infoNotices: parsed.infoNotices,
                    responseHeaders: headers,
                    error: "HTTP \(status)",
                    httpStatusCode: status,
                    rawText: rawText,
                    fetchedAt: fetchedAt
                )
            }

            return SubscriptionFetchResult(
                nodes: parsed.nodes,
                infoNotices: parsed.infoNotices,
                responseHeaders: headers,
                error: nil,
                httpStatusCode: status,
                rawText: rawText,
                fetchedAt: fetchedAt
            )
        } catch {
            return SubscriptionFetchResult(
                error: error.localizedDescription,
                fetchedAt: Date()
            )
        }
    }

    private func decodeBody(_ data: Data, response: HTTPURLResponse?) -> String {
        if let encodingName = response?.textEncodingName,
           let encoding = Self.stringEncoding(named: encodingName),
           let string = String(data: data, encoding: encoding) {
            return string
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func stringEncoding(named name: String) -> String.Encoding? {
        switch name.lowercased() {
        case "utf-8", "utf8":
            return .utf8
        case "windows-1251", "cp1251":
            return .windowsCP1251
        case "windows-1252", "cp1252":
            return .windowsCP1252
        case "iso-8859-1", "latin1":
            return .isoLatin1
        default:
            return nil
        }
    }
}

// MARK: - Stable Subscription Merger

public struct SubscriptionMergeResult: Equatable, Sendable {
    public var subscription: Subscription
    public var remappedNodeKeys: [String: String]
    public var nodesUpdated: Bool
    public var error: String?

    public init(
        subscription: Subscription,
        remappedNodeKeys: [String: String] = [:],
        nodesUpdated: Bool,
        error: String? = nil
    ) {
        self.subscription = subscription
        self.remappedNodeKeys = remappedNodeKeys
        self.nodesUpdated = nodesUpdated
        self.error = error
    }
}

public enum SubscriptionMerger {
    public static let maxDevicesReachedError = "HWID device limit reached"
    public static let noValidNodesError = "Subscription returned no valid nodes"

    public static func merge(
        existing: Subscription,
        result: SubscriptionFetchResult
    ) -> SubscriptionMergeResult {
        merge(
            existing: existing,
            nodes: result.nodes,
            infoNotices: result.infoNotices,
            responseHeaders: result.responseHeaders,
            error: result.error,
            fetchedAt: result.fetchedAt
        )
    }

    public static func merge(
        subscription: Subscription,
        result: SubscriptionFetchResult
    ) -> SubscriptionMergeResult {
        merge(existing: subscription, result: result)
    }

    public static func merge(
        existing: Subscription,
        parsed: ParsedSubscriptionContent,
        responseHeaders: SubscriptionResponseHeaders = SubscriptionResponseHeaders(),
        error: String? = nil,
        fetchedAt: Date = Date()
    ) -> SubscriptionMergeResult {
        merge(
            existing: existing,
            nodes: parsed.nodes,
            infoNotices: parsed.infoNotices,
            responseHeaders: responseHeaders,
            error: error,
            fetchedAt: fetchedAt
        )
    }

    public static func merge(
        existing: Subscription,
        nodes: [ServerNode],
        infoNotices: [String] = [],
        responseHeaders: SubscriptionResponseHeaders = SubscriptionResponseHeaders(),
        error: String? = nil,
        fetchedAt: Date = Date()
    ) -> SubscriptionMergeResult {
        var updated = existing
        let validNodes = nodes.filter { isValidEndpoint(server: $0.server, port: $0.port) }
        let deduplicatedNotices = deduplicate(infoNotices)
        let hwidStatus = responseHeaders.hwidStatus
        let maxDevicesReached = hwidStatus?.maxDevicesReached == true
        let explicitError = ParsingSupport.nonEmpty(error)
        let mustPreserveNodes = explicitError != nil || maxDevicesReached || validNodes.isEmpty

        if mustPreserveNodes {
            let message: String
            if let explicitError {
                message = explicitError
            } else if maxDevicesReached {
                message = maxDevicesReachedError
            } else {
                message = noValidNodesError
            }

            updated.lastError = message
            if let hwidStatus {
                updated.hwidStatus = hwidStatus
            } else if maxDevicesReached {
                updated.hwidStatus = HWIDResponseStatus(maxDevicesReached: true)
            }
            if !deduplicatedNotices.isEmpty {
                updated.infoNotices = deduplicatedNotices
            }
            applyMetadata(
                from: responseHeaders,
                to: &updated,
                includeHWIDStatus: hwidStatus != nil
            )
            return SubscriptionMergeResult(
                subscription: updated,
                remappedNodeKeys: [:],
                nodesUpdated: false,
                error: message
            )
        }

        let stableNodes = preserveNodeIDs(in: validNodes, from: existing.nodes)
        let remapping = resolveNodeKeyRemapping(old: existing.nodes, new: stableNodes)
        updated.nodes = stableNodes
        updated.infoNotices = deduplicatedNotices
        updated.lastError = nil
        updated.lastUpdated = fetchedAt
        updated.hwidStatus = hwidStatus

        if let selected = existing.selectedNodeKey {
            if let mapped = remapping[selected] {
                updated.selectedNodeKey = mapped
            } else if validNodes.contains(where: { $0.nodeKey == selected }) {
                updated.selectedNodeKey = selected
            } else {
                updated.selectedNodeKey = nil
            }
        }

        applyMetadata(
            from: responseHeaders,
            to: &updated,
            includeHWIDStatus: false
        )

        return SubscriptionMergeResult(
            subscription: updated,
            remappedNodeKeys: remapping,
            nodesUpdated: true,
            error: nil
        )
    }

    private static func preserveNodeIDs(
        in nodes: [ServerNode],
        from existing: [ServerNode]
    ) -> [ServerNode] {
        var existingIDsByNodeKey: [String: [UUID]] = [:]
        for node in existing {
            existingIDsByNodeKey[node.nodeKey, default: []].append(node.id)
        }
        guard !existingIDsByNodeKey.isEmpty else {
            return nodes
        }

        return nodes.map { node in
            guard var availableIDs = existingIDsByNodeKey[node.nodeKey],
                  !availableIDs.isEmpty else {
                return node
            }
            let preservedID = availableIDs.removeFirst()
            existingIDsByNodeKey[node.nodeKey] = availableIDs
            var stabilized = node
            stabilized.id = preservedID
            return stabilized
        }
    }

    public static func merge(
        subscriptionID: UUID,
        result: SubscriptionFetchResult,
        config: inout NativeVPNConfig
    ) -> SubscriptionMergeResult? {
        guard let index = config.subscriptions.firstIndex(where: { $0.id == subscriptionID }) else {
            return nil
        }
        let mergeResult = merge(existing: config.subscriptions[index], result: result)
        config.subscriptions[index] = mergeResult.subscription
        if !mergeResult.remappedNodeKeys.isEmpty {
            config.applySubscriptionNodeKeyRemap(
                mergeResult.remappedNodeKeys,
                subscriptionID: subscriptionID
            )
        }
        return mergeResult
    }

    public static func merge(
        result: SubscriptionFetchResult,
        into config: inout NativeVPNConfig,
        subscriptionID: UUID
    ) -> SubscriptionMergeResult? {
        merge(subscriptionID: subscriptionID, result: result, config: &config)
    }

    public static func applyNodeKeyRemap(
        _ remappedNodeKeys: [String: String],
        subscriptionID: UUID,
        to config: inout NativeVPNConfig
    ) {
        config.applySubscriptionNodeKeyRemap(
            remappedNodeKeys,
            subscriptionID: subscriptionID
        )
    }

    public static func remapTarget(
        _ target: RouteTarget,
        subscriptionID: UUID,
        remappedNodeKeys: [String: String]
    ) -> RouteTarget {
        guard case .specificServer(
            let targetSubscriptionID,
            let nodeKey,
            let fallbackToSubAuto
        ) = target,
        targetSubscriptionID == subscriptionID,
        let mappedKey = remappedNodeKeys[nodeKey] else {
            return target
        }
        return .specificServer(
            subscriptionID: targetSubscriptionID,
            nodeKey: mappedKey,
            fallbackToSubAuto: fallbackToSubAuto
        )
    }

    // MARK: - Node Key Resolution

    static func resolveNodeKeyRemapping(
        old: [ServerNode],
        new: [ServerNode]
    ) -> [String: String] {
        guard !old.isEmpty, !new.isEmpty else { return [:] }

        let newKeys = Set(new.map(\.nodeKey))
        var newByEndpoint: [String: [String]] = [:]
        var newByName: [String: [String]] = [:]

        for node in new {
            let endpointKey = endpointResolutionKey(node)
            newByEndpoint[endpointKey, default: []].append(node.nodeKey)
            let nameKey = node.strippedName.lowercased()
            if !nameKey.isEmpty {
                newByName[nameKey, default: []].append(node.nodeKey)
            }
        }

        var remapped: [String: String] = [:]
        for oldNode in old {
            if newKeys.contains(oldNode.nodeKey) {
                continue
            }

            // Level 2: exact protocol + normalized server + port.
            if let endpointMatches = newByEndpoint[endpointResolutionKey(oldNode)],
               endpointMatches.count == 1,
               let mapped = endpointMatches.first {
                if mapped != oldNode.nodeKey {
                    remapped[oldNode.nodeKey] = mapped
                }
                continue
            }

            // Level 3: unique stripped name within this subscription, allowing
            // an IP relay or hostname to change.
            let nameKey = oldNode.strippedName.lowercased()
            if !nameKey.isEmpty,
               let nameMatches = newByName[nameKey],
               nameMatches.count == 1,
               let mapped = nameMatches.first,
               mapped != oldNode.nodeKey {
                remapped[oldNode.nodeKey] = mapped
            }
        }
        return remapped
    }

    private static func endpointResolutionKey(_ node: ServerNode) -> String {
        let normalizedServer = node.server
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return "\(node.proto.rawValue)|\(normalizedServer)|\(node.port)"
    }

    private static func isValidEndpoint(server: String, port: Int) -> Bool {
        guard port > 0, port <= 65535 else { return false }
        var normalized = server
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if normalized.hasPrefix("["), normalized.hasSuffix("]"), normalized.count >= 2 {
            normalized.removeFirst()
            normalized.removeLast()
        }
        return !["127.0.0.1", "0.0.0.0", "::1", "localhost", ""].contains(normalized)
    }

    private static func applyMetadata(
        from headers: SubscriptionResponseHeaders,
        to subscription: inout Subscription,
        includeHWIDStatus: Bool
    ) {
        if subscription.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let title = headers.profileTitle {
            subscription.name = title
        }
        if let userInfo = headers.userInfo {
            subscription.userInfo = userInfo
        }
        if let interval = headers.updateIntervalHours {
            subscription.autoUpdateIntervalHours = interval
        }
        if let webPageURL = headers.webPageURL {
            subscription.webPageURL = webPageURL
        }
        if let supportURL = headers.supportURL {
            subscription.supportURL = supportURL
        }
        if let announce = headers.announce {
            subscription.announce = announce
        }
        if includeHWIDStatus, let hwidStatus = headers.hwidStatus {
            subscription.hwidStatus = hwidStatus
        }
    }

    private static func deduplicate(_ notices: [String]) -> [String] {
        var result: [String] = []
        for notice in notices {
            guard let trimmed = ParsingSupport.nonEmpty(notice),
                  !result.contains(trimmed) else {
                continue
            }
            result.append(trimmed)
        }
        return result
    }
}

public extension NativeVPNConfig {
    mutating func applySubscriptionNodeKeyRemap(
        _ remappedNodeKeys: [String: String],
        subscriptionID: UUID
    ) {
        guard !remappedNodeKeys.isEmpty else { return }

        if let index = subscriptions.firstIndex(where: { $0.id == subscriptionID }),
           let selected = subscriptions[index].selectedNodeKey,
           let mapped = remappedNodeKeys[selected] {
            subscriptions[index].selectedNodeKey = mapped
        }

        activeGlobalTarget = SubscriptionMerger.remapTarget(
            activeGlobalTarget,
            subscriptionID: subscriptionID,
            remappedNodeKeys: remappedNodeKeys
        )
        for index in appRules.indices {
            appRules[index].target = SubscriptionMerger.remapTarget(
                appRules[index].target,
                subscriptionID: subscriptionID,
                remappedNodeKeys: remappedNodeKeys
            )
        }
        for index in hostRules.indices {
            hostRules[index].target = SubscriptionMerger.remapTarget(
                hostRules[index].target,
                subscriptionID: subscriptionID,
                remappedNodeKeys: remappedNodeKeys
            )
        }
    }
}
