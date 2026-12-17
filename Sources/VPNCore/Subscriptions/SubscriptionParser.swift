import Foundation

public struct ParsedSubscriptionContent: Hashable, Sendable {
    public var nodes: [ServerNode]
    public var infoNotices: [String]

    public init(nodes: [ServerNode] = [], infoNotices: [String] = []) {
        self.nodes = nodes
        self.infoNotices = infoNotices
    }
}

/// Auto-detects subscription payload formats and filters informational dummy nodes.
public enum SubscriptionParser {
    private static let invalidServerValues: Set<String> = [
        "127.0.0.1",
        "0.0.0.0",
        "::1",
        "localhost",
        "",
    ]

    private static let informationalMarkers: [String] = [
        "📊",
        "осталось",
        "traffic",
        "expire",
        "max devices reached",
        "превышен лимит",
    ]

    public static func parse(
        rawText: String,
        defaultNamePrefix: String? = nil
    ) -> ParsedSubscriptionContent {
        let text = normalizedDocumentText(rawText)
        guard !text.isEmpty else { return ParsedSubscriptionContent() }

        let prefix = ParsingSupport.nonEmpty(defaultNamePrefix)

        // 1. Sing-box JSON
        if let singBoxNodes = SingBoxJSONParser.parseIfPresent(text, defaultNamePrefix: prefix),
           !singBoxNodes.isEmpty {
            return filterInvalidNodes(singBoxNodes)
        }

        // 1b. Xray JSON (single config object or Happ/v2rayN multi-config array)
        if let xrayNodes = XrayJSONParser.parseIfPresent(text, defaultNamePrefix: prefix) {
            return filterInvalidNodes(xrayNodes)
        }

        // 2. Clash / Mihomo YAML
        if ClashYAMLParser.extractProxies(from: text) != nil {
            let nodes = ClashYAMLParser.parse(yaml: text, defaultNamePrefix: prefix)
            return filterInvalidNodes(nodes)
        }

        // 3. WireGuard / AmneziaWG .conf
        if WireGuardConfParser.looksLikeConfig(text) {
            let nodes = WireGuardConfParser.parseAll(text, defaultNamePrefix: prefix)
            return filterInvalidNodes(nodes)
        }

        // 4. Plain URI list
        if containsSupportedURIScheme(text) {
            return parsePlainURIList(text, defaultNamePrefix: prefix)
        }

        // 5. Base64-encoded URI list (standard or URL-safe, optional padding)
        if let decoded = decodeBase64Subscription(text),
           containsSupportedURIScheme(decoded) {
            return parsePlainURIList(decoded, defaultNamePrefix: prefix)
        }

        return ParsedSubscriptionContent()
    }

    public static func parse(data: Data, defaultNamePrefix: String? = nil) -> ParsedSubscriptionContent {
        let text = String(data: data, encoding: .utf8)
            ?? String(decoding: data, as: UTF8.self)
        return parse(rawText: text, defaultNamePrefix: defaultNamePrefix)
    }

    public static func isInformationalName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return informationalMarkers.contains(where: { lowered.contains($0) })
    }

    // MARK: - URI Lists

    private static func parsePlainURIList(
        _ text: String,
        defaultNamePrefix: String?
    ) -> ParsedSubscriptionContent {
        var rawNodes: [ServerNode] = []
        var preliminaryNotices: [String] = []
        var uriOrdinal = 0

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix(";") else {
                continue
            }

            if supportedScheme(of: line) != nil {
                let fallbackName = defaultNamePrefix.map {
                    "\($0) \(uriOrdinal + 1)"
                }
                uriOrdinal += 1
                if let node = URIParser.parse(line, defaultName: fallbackName) {
                    rawNodes.append(node)
                } else if let raw = RawURIComponents.parse(line),
                          let fragment = ParsingSupport.nonEmpty(raw.fragment),
                          isInformationalName(fragment) || rawEndpointLooksInvalid(raw.rawHostPort) {
                    appendUnique(fragment, to: &preliminaryNotices)
                }
            } else if isInformationalName(line) {
                appendUnique(line, to: &preliminaryNotices)
            }
        }

        var filtered = filterInvalidNodes(rawNodes)
        for notice in preliminaryNotices where !filtered.infoNotices.contains(notice) {
            filtered.infoNotices.append(notice)
        }
        return filtered
    }

    private static func filterInvalidNodes(_ nodes: [ServerNode]) -> ParsedSubscriptionContent {
        var validNodes: [ServerNode] = []
        var notices: [String] = []

        for node in nodes {
            let normalizedServer = normalizeServer(node.server)
            let invalidServer = invalidServerValues.contains(normalizedServer)
            let invalidPort = node.port <= 0 || node.port > 65535

            if invalidServer || invalidPort {
                let notice = ParsingSupport.nonEmpty(node.name)
                    ?? ParsingSupport.nonEmpty(node.strippedName)
                    ?? "\(node.server):\(node.port)"
                appendUnique(notice, to: &notices)
            } else {
                validNodes.append(node)
            }
        }

        return ParsedSubscriptionContent(nodes: validNodes, infoNotices: notices)
    }

    private static func normalizeServer(_ server: String) -> String {
        var value = server
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if value.hasPrefix("["), value.hasSuffix("]"), value.count >= 2 {
            value.removeFirst()
            value.removeLast()
        }
        return value
    }

    private static func appendUnique(_ value: String, to notices: inout [String]) {
        guard let trimmed = ParsingSupport.nonEmpty(value), !notices.contains(trimmed) else {
            return
        }
        notices.append(trimmed)
    }

    // MARK: - Format Detection

    private static func normalizedDocumentText(_ raw: String) -> String {
        var text = raw
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func supportedScheme(of line: String) -> String? {
        guard let separator = line.range(of: "://") else { return nil }
        let candidate = line[..<separator.lowerBound]
        guard !candidate.isEmpty,
              candidate.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }) else {
            return nil
        }
        let scheme = candidate.lowercased()
        return URIParser.supportedSchemes.contains(scheme) ? scheme : nil
    }

    private static func containsSupportedURIScheme(_ text: String) -> Bool {
        text.components(separatedBy: .newlines).contains { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix(";") else {
                return false
            }
            return supportedScheme(of: line) != nil
        }
    }

    private static func decodeBase64Subscription(_ text: String) -> String? {
        let compact = text.filter { !$0.isWhitespace }
        guard compact.count >= 8 else { return nil }
        let decodedInput = ParsingSupport.percentDecode(compact)
        guard let data = Base64Support.decode(decodedInput),
              let decoded = String(data: data, encoding: .utf8) else {
            return nil
        }
        var normalized = decoded
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        return normalized
    }

    private static func rawEndpointLooksInvalid(_ rawHostPort: String) -> Bool {
        let lowered = rawHostPort.lowercased()
        return lowered.hasPrefix("127.0.0.1")
            || lowered.hasPrefix("0.0.0.0")
            || lowered.hasPrefix("[::1]")
            || lowered.hasPrefix("::1")
            || lowered.hasPrefix("localhost")
            || lowered.hasPrefix(":")
    }
}

// MARK: - Sing-box JSON

enum SingBoxJSONParser {
    private static let nonProxyTypes: Set<String> = [
        "direct",
        "block",
        "dns",
        "selector",
        "urltest",
        "loadbalance",
        "loadbalancer",
        "fallback",
    ]

    static func parseIfPresent(
        _ text: String,
        defaultNamePrefix: String?
    ) -> [ServerNode]? {
        guard text.hasPrefix("{"),
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []),
              let rawRoot = ParsingValue.rawDictionary(object) else {
            return nil
        }

        let root = ParsingValue.dictionary(rawRoot) ?? [:]
        let outbounds = root["outbounds"] as? [Any]
        let endpoints = root["endpoints"] as? [Any]
        guard outbounds != nil || endpoints != nil else { return nil }

        var nodes: [ServerNode] = []
        var ordinal = 0

        for item in outbounds ?? [] {
            nodes.append(contentsOf: parseOutbound(
                item,
                defaultNamePrefix: defaultNamePrefix,
                ordinal: &ordinal
            ))
        }
        for item in endpoints ?? [] {
            nodes.append(contentsOf: parseOutbound(
                item,
                defaultNamePrefix: defaultNamePrefix,
                ordinal: &ordinal
            ))
        }
        return nodes
    }

    private static func parseOutbound(
        _ value: Any,
        defaultNamePrefix: String?,
        ordinal: inout Int
    ) -> [ServerNode] {
        guard let raw = ParsingValue.rawDictionary(value) else { return [] }
        let d = ParsingValue.dictionary(raw) ?? [:]
        guard let rawType = ParsingValue.string(d["type"]),
              let type = ParsingSupport.nonEmpty(rawType)?.lowercased() else {
            return []
        }
        let normalizedType = ParsingValue.normalizedKey(type)
        guard !nonProxyTypes.contains(normalizedType) else { return [] }

        if normalizedType == "wireguard" || normalizedType == "amneziawg" {
            return parseWireGuard(
                raw: raw,
                d: d,
                forceAmnezia: normalizedType == "amneziawg",
                defaultNamePrefix: defaultNamePrefix,
                ordinal: &ordinal
            )
        }

        let server = ParsingSupport.nonEmpty(ParsingValue.string(d["server"]))
        let port = ParsingValue.int(d["serverport"]) ?? ParsingValue.int(d["port"])
        guard let server, let port else { return [] }

        let tag = ParsingSupport.nonEmpty(ParsingValue.string(d["tag"]))
        ordinal += 1
        let fallbackName = defaultNamePrefix.map { "\($0) \(ordinal)" }

        switch normalizedType {
        case "vless":
            return [vlessNode(d, server: server, port: port, tag: tag, fallback: fallbackName)]
        case "vmess":
            let security = ParsingSupport.nonEmpty(ParsingValue.string(d["security"]))
            let method = ParsingSupport.nonEmpty(
                ParsingValue.string(d["cipher"]) ?? security
            )
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .vmess, server: server, port: port),
                proto: .vmess,
                server: server,
                port: port,
                uuid: ParsingSupport.nonEmpty(ParsingValue.string(d["uuid"])),
                method: method,
                alterId: ParsingValue.int(d["alterid"]),
                packetEncoding: ParsingSupport.nonEmpty(
                    ParsingValue.string(d["packetencoding"])
                ),
                tls: parseTLS(d, impliedEnabled: false),
                transport: parseTransport(d)
            )]
        case "trojan":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .trojan, server: server, port: port),
                proto: .trojan,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                flow: ParsingSupport.nonEmpty(ParsingValue.string(d["flow"])),
                tls: parseTLS(d, impliedEnabled: true),
                transport: parseTransport(d)
            )]
        case "shadowsocks":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .shadowsocks, server: server, port: port),
                proto: .shadowsocks,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                method: ParsingSupport.nonEmpty(ParsingValue.string(d["method"])),
                plugin: ParsingSupport.nonEmpty(ParsingValue.string(d["plugin"])),
                pluginOpts: ParsingSupport.nonEmpty(ParsingValue.string(d["pluginopts"]))
            )]
        case "shadowtls":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .shadowtls, server: server, port: port),
                proto: .shadowtls,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                shadowTLSVersion: ParsingValue.int(d["version"]) ?? 3,
                tls: parseTLS(d, impliedEnabled: true),
                detourNodeKey: ParsingSupport.nonEmpty(ParsingValue.string(d["detour"]))
            )]
        case "hysteria2", "hy2":
            var obfsType = ParsingSupport.nonEmpty(ParsingValue.string(d["obfs"]))
            var obfsPassword = ParsingSupport.nonEmpty(ParsingValue.string(d["obfspassword"]))
            if let obfs = ParsingValue.dictionary(d["obfs"]) {
                obfsType = ParsingSupport.nonEmpty(ParsingValue.string(obfs["type"]))
                obfsPassword = obfsPassword
                    ?? ParsingSupport.nonEmpty(ParsingValue.string(obfs["password"]))
            }
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .hysteria2, server: server, port: port),
                proto: .hysteria2,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                obfsType: obfsType,
                obfsPassword: obfsPassword,
                upMbps: ParsingSupport.parseBandwidthMbps(ParsingValue.string(d["upmbps"])),
                downMbps: ParsingSupport.parseBandwidthMbps(ParsingValue.string(d["downmbps"])),
                tls: parseTLS(d, impliedEnabled: true)
            )]
        case "hysteria":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .hysteria, server: server, port: port),
                proto: .hysteria,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(
                    ParsingValue.string(d["authstr"])
                        ?? ParsingValue.string(d["auth"])
                ),
                obfsType: ParsingSupport.nonEmpty(ParsingValue.string(d["obfs"])),
                obfsPassword: ParsingSupport.nonEmpty(ParsingValue.string(d["obfspassword"])),
                upMbps: ParsingSupport.parseBandwidthMbps(ParsingValue.string(d["upmbps"])),
                downMbps: ParsingSupport.parseBandwidthMbps(ParsingValue.string(d["downmbps"])),
                tls: parseTLS(d, impliedEnabled: true)
            )]
        case "tuic":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .tuic, server: server, port: port),
                proto: .tuic,
                server: server,
                port: port,
                uuid: ParsingSupport.nonEmpty(ParsingValue.string(d["uuid"])),
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                congestionControl: ParsingSupport.nonEmpty(
                    ParsingValue.string(d["congestioncontrol"])
                ),
                udpRelayMode: ParsingSupport.nonEmpty(
                    ParsingValue.string(d["udprelaymode"])
                ),
                tls: parseTLS(d, impliedEnabled: true)
            )]
        case "anytls":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .anytls, server: server, port: port),
                proto: .anytls,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                tls: parseTLS(d, impliedEnabled: true)
            )]
        case "masque":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .masque, server: server, port: port),
                proto: .masque,
                server: server,
                port: port,
                privateKey: ParsingSupport.nonEmpty(ParsingValue.string(d["privatekey"])),
                tls: parseTLS(d, impliedEnabled: true),
                rawSingBoxJSON: ParsingValue.jsonString(raw)
            )]
        case "socks":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .socks, server: server, port: port),
                proto: .socks,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                username: ParsingSupport.nonEmpty(ParsingValue.string(d["username"])),
                tls: parseTLS(d, impliedEnabled: false)
            )]
        case "http":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .http, server: server, port: port),
                proto: .http,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                username: ParsingSupport.nonEmpty(ParsingValue.string(d["username"])),
                tls: parseTLS(d, impliedEnabled: false)
            )]
        case "ssh":
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .ssh, server: server, port: port),
                proto: .ssh,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(d["password"])),
                username: ParsingSupport.nonEmpty(ParsingValue.string(d["username"])),
                privateKey: firstString(d["privatekey"])
            )]
        default:
            return [ServerNode(
                name: nodeName(tag: tag, fallback: fallbackName, proto: .rawSingBox, server: server, port: port),
                proto: .rawSingBox,
                server: server,
                port: port,
                rawSingBoxJSON: ParsingValue.jsonString(raw)
            )]
        }
    }

    private static func vlessNode(
        _ d: [String: Any],
        server: String,
        port: Int,
        tag: String?,
        fallback: String?
    ) -> ServerNode {
        ServerNode(
            name: nodeName(tag: tag, fallback: fallback, proto: .vless, server: server, port: port),
            proto: .vless,
            server: server,
            port: port,
            uuid: ParsingSupport.nonEmpty(ParsingValue.string(d["uuid"])),
            flow: ParsingSupport.nonEmpty(ParsingValue.string(d["flow"])),
            packetEncoding: ParsingSupport.nonEmpty(
                ParsingValue.string(d["packetencoding"])
            ),
            tls: parseTLS(d, impliedEnabled: false),
            transport: parseTransport(d)
        )
    }

    private static func parseWireGuard(
        raw: [String: Any],
        d: [String: Any],
        forceAmnezia: Bool,
        defaultNamePrefix: String?,
        ordinal: inout Int
    ) -> [ServerNode] {
        guard let privateKey = ParsingSupport.nonEmpty(ParsingValue.string(d["privatekey"])) else {
            return []
        }
        let addresses = ParsingValue.stringArray(d["address"])
            ?? ParsingValue.stringArray(d["localaddress"])
            ?? []
        let mtu = ParsingValue.int(d["mtu"])
        let baseTag = ParsingSupport.nonEmpty(ParsingValue.string(d["tag"]))

        let peers = (d["peers"] as? [Any]) ?? []
        var peerDictionaries: [[String: Any]] = []
        if !peers.isEmpty {
            peerDictionaries = peers.compactMap { ParsingValue.dictionary($0) }
        } else if let server = ParsingSupport.nonEmpty(ParsingValue.string(d["server"])),
                  let port = ParsingValue.int(d["serverport"]) ?? ParsingValue.int(d["port"]),
                  let publicKey = ParsingSupport.nonEmpty(
                    ParsingValue.string(d["publickey"])
                        ?? ParsingValue.string(d["peerpublickey"])
                  ) {
            peerDictionaries = [[
                "address": server,
                "port": port,
                "publickey": publicKey,
                "presharedkey": d["presharedkey"] ?? d["psk"] ?? "",
                "reserved": d["reserved"] ?? [],
            ]]
        }
        guard !peerDictionaries.isEmpty else { return [] }

        var nodes: [ServerNode] = []
        for (peerIndex, peer) in peerDictionaries.enumerated() {
            guard let server = ParsingSupport.nonEmpty(
                    ParsingValue.string(peer["address"])
                        ?? ParsingValue.string(peer["server"])
                ),
                let port = ParsingValue.int(peer["port"]) ?? ParsingValue.int(peer["serverport"]),
                let publicKey = ParsingSupport.nonEmpty(
                    ParsingValue.string(peer["publickey"])
                        ?? ParsingValue.string(peer["peerpublickey"])
                ) else {
                continue
            }

            let wireGuard = WireGuardConfig(
                privateKey: privateKey,
                peerPublicKey: publicKey,
                preSharedKey: ParsingSupport.nonEmpty(
                    ParsingValue.string(peer["presharedkey"])
                        ?? ParsingValue.string(d["presharedkey"])
                        ?? ParsingValue.string(d["psk"])
                ),
                localAddresses: addresses,
                mtu: mtu,
                reserved: ParsingSupport.byteList(from: peer["reserved"] ?? d["reserved"]),
                jc: ParsingValue.int(peer["jc"] ?? d["jc"]),
                jmin: ParsingValue.int(peer["jmin"] ?? d["jmin"]),
                jmax: ParsingValue.int(peer["jmax"] ?? d["jmax"]),
                s1: ParsingValue.int(peer["s1"] ?? d["s1"]),
                s2: ParsingValue.int(peer["s2"] ?? d["s2"]),
                s3: ParsingValue.int(peer["s3"] ?? d["s3"]),
                s4: ParsingValue.int(peer["s4"] ?? d["s4"]),
                h1: ParsingSupport.nonEmpty(ParsingValue.string(peer["h1"] ?? d["h1"])),
                h2: ParsingSupport.nonEmpty(ParsingValue.string(peer["h2"] ?? d["h2"])),
                h3: ParsingSupport.nonEmpty(ParsingValue.string(peer["h3"] ?? d["h3"])),
                h4: ParsingSupport.nonEmpty(ParsingValue.string(peer["h4"] ?? d["h4"])),
                i1: ParsingSupport.nonEmpty(ParsingValue.string(peer["i1"] ?? d["i1"])),
                i2: ParsingSupport.nonEmpty(ParsingValue.string(peer["i2"] ?? d["i2"])),
                i3: ParsingSupport.nonEmpty(ParsingValue.string(peer["i3"] ?? d["i3"])),
                i4: ParsingSupport.nonEmpty(ParsingValue.string(peer["i4"] ?? d["i4"])),
                i5: ParsingSupport.nonEmpty(ParsingValue.string(peer["i5"] ?? d["i5"]))
            )
            let proto: ProxyProtocol = forceAmnezia || wireGuard.isAmneziaWG
                ? .amneziawg
                : .wireguard
            ordinal += 1
            let fallback = defaultNamePrefix.map { "\($0) \(ordinal)" }
            var name = nodeName(
                tag: baseTag,
                fallback: fallback,
                proto: proto,
                server: server,
                port: port
            )
            if peerDictionaries.count > 1 {
                name += " \(peerIndex + 1)"
            }
            nodes.append(ServerNode(
                name: name,
                proto: proto,
                server: server,
                port: port,
                wireGuard: wireGuard
            ))
        }
        return nodes
    }

    // MARK: - Sing-box TLS / Transport / Naming

    private static func parseTLS(
        _ d: [String: Any],
        impliedEnabled: Bool
    ) -> TLSConfig? {
        let tls = ParsingValue.dictionary(d["tls"])
        let explicitEnabled = ParsingValue.bool(tls?["enabled"])
        let reality = ParsingValue.dictionary(tls?["reality"])
        let realityPublicKey = ParsingSupport.nonEmpty(
            ParsingValue.string(reality?["publickey"])
        )
        let realityEnabled = ParsingValue.bool(reality?["enabled"]) == true
            || realityPublicKey != nil

        if explicitEnabled == false, !impliedEnabled, !realityEnabled {
            return nil
        }
        let enabled = impliedEnabled || explicitEnabled == true || realityEnabled
        guard enabled else { return nil }

        let utls = ParsingValue.dictionary(tls?["utls"])
        let serverName = ParsingSupport.nonEmpty(
            ParsingValue.string(tls?["servername"])
                ?? ParsingValue.string(d["servername"])
        )
        let fingerprint = ParsingSupport.nonEmpty(
            ParsingValue.string(utls?["fingerprint"])
                ?? ParsingValue.string(tls?["fingerprint"])
        )
        let realityShortID = ParsingSupport.nonEmpty(
            ParsingValue.string(reality?["shortid"])
        )
        let mlkem = ParsingSupport.nonEmpty(
            ParsingValue.string(reality?["mlkem768"])
                ?? ParsingValue.string(reality?["pqv"])
        )

        return TLSConfig(
            enabled: true,
            serverName: serverName,
            insecure: ParsingValue.bool(tls?["insecure"]) ?? false,
            alpn: ParsingValue.stringArray(tls?["alpn"]),
            fingerprint: fingerprint,
            realityPublicKey: realityPublicKey,
            realityShortID: realityShortID,
            realityMLKEM768: mlkem
        )
    }

    private static func parseTransport(_ d: [String: Any]) -> TransportConfig? {
        guard let transport = ParsingValue.dictionary(d["transport"]) else {
            return nil
        }
        let type = ParsingSupport.normalizeTransportType(
            ParsingValue.string(transport["type"]) ?? "tcp"
        )
        let headers = headersDictionary(transport["headers"])
        var host = firstString(transport["host"])
        if host == nil, let headers {
            host = headers.first(where: { $0.key.lowercased() == "host" })?.value
        }
        let mode = ParsingSupport.nonEmpty(ParsingValue.string(transport["mode"]))
        let extra = ParsingValue.jsonString(transport["extra"])

        return TransportConfig(
            type: type,
            path: ParsingSupport.nonEmpty(ParsingValue.string(transport["path"])),
            host: host,
            serviceName: ParsingSupport.nonEmpty(
                ParsingValue.string(transport["servicename"])
            ),
            headers: headers,
            xhttpMode: type == "xhttp" ? mode : nil,
            xhttpExtraJSON: type == "xhttp" ? extra : nil
        )
    }

    private static func headersDictionary(_ value: Any?) -> [String: String]? {
        guard let raw = ParsingValue.rawDictionary(value) else { return nil }
        var result: [String: String] = [:]
        for (key, item) in raw {
            if let array = item as? [Any] {
                let joined = array.compactMap { ParsingValue.string($0) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
                if !joined.isEmpty {
                    result[key] = joined
                }
            } else if let string = ParsingValue.string(item),
                      let trimmed = ParsingSupport.nonEmpty(string) {
                result[key] = trimmed
            }
        }
        return result.isEmpty ? nil : result
    }

    private static func firstString(_ value: Any?) -> String? {
        if let array = value as? [Any] {
            for item in array {
                if let string = ParsingValue.string(item),
                   let nonEmpty = ParsingSupport.nonEmpty(string) {
                    return nonEmpty
                }
            }
            return nil
        }
        return ParsingSupport.nonEmpty(ParsingValue.string(value))
    }

    private static func nodeName(
        tag: String?,
        fallback: String?,
        proto: ProxyProtocol,
        server: String,
        port: Int
    ) -> String {
        if let tag = ParsingSupport.nonEmpty(tag) {
            return tag
        }
        if let fallback = ParsingSupport.nonEmpty(fallback) {
            return fallback
        }
        return ParsingSupport.fallbackNodeName(
            prefix: nil,
            index: 0,
            proto: proto,
            server: server,
            port: port
        )
    }
}
