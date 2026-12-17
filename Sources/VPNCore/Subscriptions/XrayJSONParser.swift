import Foundation

/// Parses Xray-core JSON configs — both a single config object `{ "outbounds": [...] }`
/// and multi-config arrays `[ { "remarks": "...", "outbounds": [...] }, ... ]`
/// returned by modern Happ / Remnawave / Marzban / v2rayN panels.
enum XrayJSONParser {
    private static let ignoredProtocols: Set<String> = [
        "freedom",
        "blackhole",
        "dns",
        "fragment",
        "loopback",
    ]

    static func parseIfPresent(
        _ text: String,
        defaultNamePrefix: String?
    ) -> [ServerNode]? {
        guard text.hasPrefix("{") || text.hasPrefix("["),
              let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return nil
        }

        let configs: [[String: Any]]
        if let array = root as? [Any] {
            let dicts = array.compactMap { ParsingValue.rawDictionary($0) }
            guard !dicts.isEmpty, dicts.contains(where: { isXrayConfig($0) }) else {
                return nil
            }
            configs = dicts
        } else if let dict = ParsingValue.rawDictionary(root), isXrayConfig(dict) {
            configs = [dict]
        } else {
            return nil
        }

        var nodes: [ServerNode] = []
        var ordinal = 0

        for config in configs {
            let d = ParsingValue.dictionary(config) ?? [:]
            let remarks = ParsingSupport.nonEmpty(ParsingValue.string(d["remarks"]))
            let outbounds = (d["outbounds"] as? [Any]) ?? []

            var configNodes: [ServerNode] = []
            for ob in outbounds {
                if let node = parseOutbound(
                    ob,
                    remarks: remarks,
                    defaultNamePrefix: defaultNamePrefix,
                    ordinal: &ordinal
                ) {
                    configNodes.append(node)
                }
            }
            // If a single Xray config in an array has multiple proxy outbounds (e.g. balancer/chain),
            // keep the primary ones cleanly tagged.
            nodes.append(contentsOf: configNodes)
        }

        return nodes
    }

    private static func isXrayConfig(_ raw: [String: Any]) -> Bool {
        let d = ParsingValue.dictionary(raw) ?? [:]
        guard let outbounds = d["outbounds"] as? [Any] else { return false }
        return outbounds.contains { item in
            guard let ob = ParsingValue.dictionary(item) else { return false }
            return ob["protocol"] != nil
        }
    }

    private static func parseOutbound(
        _ value: Any,
        remarks: String?,
        defaultNamePrefix: String?,
        ordinal: inout Int
    ) -> ServerNode? {
        guard let d = ParsingValue.dictionary(value),
              let rawProto = ParsingSupport.nonEmpty(ParsingValue.string(d["protocol"]))?.lowercased(),
              !ignoredProtocols.contains(rawProto) else {
            return nil
        }

        let tag = ParsingSupport.nonEmpty(ParsingValue.string(d["tag"]))
        let settings = ParsingValue.dictionary(d["settings"]) ?? [:]
        let stream = ParsingValue.dictionary(d["streamsettings"]) ?? [:]

        switch rawProto {
        case "vless":
            guard let vnext = (settings["vnext"] as? [Any])?.first.flatMap(ParsingValue.dictionary),
                  let server = ParsingSupport.nonEmpty(ParsingValue.string(vnext["address"])),
                  let port = ParsingValue.int(vnext["port"]),
                  let user = (vnext["users"] as? [Any])?.first.flatMap(ParsingValue.dictionary),
                  let uuid = ParsingSupport.nonEmpty(ParsingValue.string(user["id"])) else {
                return nil
            }
            ordinal += 1
            let name = resolveName(remarks: remarks, tag: tag, prefix: defaultNamePrefix, ordinal: ordinal, proto: .vless, server: server, port: port)
            let flow = ParsingSupport.nonEmpty(ParsingValue.string(user["flow"]))
            return ServerNode(
                name: name,
                proto: .vless,
                server: server,
                port: port,
                uuid: uuid,
                flow: flow,
                tls: parseStreamTLS(stream, impliedEnabled: false),
                transport: parseStreamTransport(stream)
            )

        case "vmess":
            guard let vnext = (settings["vnext"] as? [Any])?.first.flatMap(ParsingValue.dictionary),
                  let server = ParsingSupport.nonEmpty(ParsingValue.string(vnext["address"])),
                  let port = ParsingValue.int(vnext["port"]),
                  let user = (vnext["users"] as? [Any])?.first.flatMap(ParsingValue.dictionary),
                  let uuid = ParsingSupport.nonEmpty(ParsingValue.string(user["id"])) else {
                return nil
            }
            ordinal += 1
            let name = resolveName(remarks: remarks, tag: tag, prefix: defaultNamePrefix, ordinal: ordinal, proto: .vmess, server: server, port: port)
            return ServerNode(
                name: name,
                proto: .vmess,
                server: server,
                port: port,
                uuid: uuid,
                method: ParsingSupport.nonEmpty(ParsingValue.string(user["security"])) ?? "auto",
                alterId: ParsingValue.int(user["alterid"]) ?? 0,
                tls: parseStreamTLS(stream, impliedEnabled: false),
                transport: parseStreamTransport(stream)
            )

        case "trojan":
            guard let srv = (settings["servers"] as? [Any])?.first.flatMap(ParsingValue.dictionary),
                  let server = ParsingSupport.nonEmpty(ParsingValue.string(srv["address"])),
                  let port = ParsingValue.int(srv["port"]),
                  let password = ParsingSupport.nonEmpty(ParsingValue.string(srv["password"])) else {
                return nil
            }
            ordinal += 1
            let name = resolveName(remarks: remarks, tag: tag, prefix: defaultNamePrefix, ordinal: ordinal, proto: .trojan, server: server, port: port)
            return ServerNode(
                name: name,
                proto: .trojan,
                server: server,
                port: port,
                password: password,
                flow: ParsingSupport.nonEmpty(ParsingValue.string(srv["flow"])),
                tls: parseStreamTLS(stream, impliedEnabled: true),
                transport: parseStreamTransport(stream)
            )

        case "shadowsocks":
            guard let srv = (settings["servers"] as? [Any])?.first.flatMap(ParsingValue.dictionary),
                  let server = ParsingSupport.nonEmpty(ParsingValue.string(srv["address"])),
                  let port = ParsingValue.int(srv["port"]),
                  let method = ParsingSupport.nonEmpty(ParsingValue.string(srv["method"])),
                  let password = ParsingSupport.nonEmpty(ParsingValue.string(srv["password"])) else {
                return nil
            }
            ordinal += 1
            let name = resolveName(remarks: remarks, tag: tag, prefix: defaultNamePrefix, ordinal: ordinal, proto: .shadowsocks, server: server, port: port)
            return ServerNode(
                name: name,
                proto: .shadowsocks,
                server: server,
                port: port,
                password: password,
                method: method
            )

        case "hysteria", "hysteria2":
            let server = ParsingSupport.nonEmpty(ParsingValue.string(settings["address"]))
            let port = ParsingValue.int(settings["port"])
            guard let server, let port else { return nil }
            let hySettings = ParsingValue.dictionary(stream["hysteriasettings"]) ?? [:]
            let version = ParsingValue.int(settings["version"]) ?? ParsingValue.int(hySettings["version"]) ?? (rawProto == "hysteria2" ? 2 : 1)
            let proto: ProxyProtocol = version >= 2 ? .hysteria2 : .hysteria
            let auth = ParsingSupport.nonEmpty(
                ParsingValue.string(hySettings["auth"])
                    ?? ParsingValue.string(settings["auth"])
                    ?? ParsingValue.string(settings["password"])
            )
            ordinal += 1
            let name = resolveName(remarks: remarks, tag: tag, prefix: defaultNamePrefix, ordinal: ordinal, proto: proto, server: server, port: port)
            return ServerNode(
                name: name,
                proto: proto,
                server: server,
                port: port,
                password: auth,
                tls: parseStreamTLS(stream, impliedEnabled: true)
            )

        case "socks", "http":
            guard let srv = (settings["servers"] as? [Any])?.first.flatMap(ParsingValue.dictionary),
                  let server = ParsingSupport.nonEmpty(ParsingValue.string(srv["address"])),
                  let port = ParsingValue.int(srv["port"]) else {
                return nil
            }
            let user = (srv["users"] as? [Any])?.first.flatMap(ParsingValue.dictionary)
            let proto: ProxyProtocol = rawProto == "socks" ? .socks : .http
            ordinal += 1
            let name = resolveName(remarks: remarks, tag: tag, prefix: defaultNamePrefix, ordinal: ordinal, proto: proto, server: server, port: port)
            return ServerNode(
                name: name,
                proto: proto,
                server: server,
                port: port,
                password: ParsingSupport.nonEmpty(ParsingValue.string(user?["pass"])),
                username: ParsingSupport.nonEmpty(ParsingValue.string(user?["user"])),
                tls: parseStreamTLS(stream, impliedEnabled: false)
            )

        default:
            return nil
        }
    }

    private static func parseStreamTLS(_ stream: [String: Any], impliedEnabled: Bool) -> TLSConfig? {
        let security = ParsingSupport.nonEmpty(ParsingValue.string(stream["security"]))?.lowercased() ?? "none"
        if security == "reality" {
            let reality = ParsingValue.dictionary(stream["realitysettings"]) ?? [:]
            return TLSConfig(
                enabled: true,
                serverName: ParsingSupport.nonEmpty(ParsingValue.string(reality["servername"])),
                insecure: false,
                alpn: nil,
                fingerprint: normalizeFingerprint(ParsingValue.string(reality["fingerprint"])) ?? "chrome",
                realityPublicKey: ParsingSupport.nonEmpty(ParsingValue.string(reality["publickey"])),
                realityShortID: ParsingSupport.nonEmpty(ParsingValue.string(reality["shortid"])),
                realityMLKEM768: ParsingSupport.nonEmpty(ParsingValue.string(reality["pqv"]) ?? ParsingValue.string(reality["mlkem768"]))
            )
        }
        if security == "tls" || impliedEnabled {
            let tls = ParsingValue.dictionary(stream["tlssettings"]) ?? [:]
            return TLSConfig(
                enabled: true,
                serverName: ParsingSupport.nonEmpty(ParsingValue.string(tls["servername"])),
                insecure: ParsingValue.bool(tls["allowinsecure"]) ?? false,
                alpn: ParsingValue.stringArray(tls["alpn"]),
                fingerprint: normalizeFingerprint(ParsingValue.string(tls["fingerprint"]))
            )
        }
        return nil
    }

    private static func parseStreamTransport(_ stream: [String: Any]) -> TransportConfig? {
        let network = ParsingSupport.normalizeTransportType(ParsingValue.string(stream["network"]))
        switch network {
        case "ws":
            let ws = ParsingValue.dictionary(stream["wssettings"]) ?? [:]
            let headers = stringMap(ws["headers"])
            let host = ParsingSupport.nonEmpty(ParsingValue.string(ws["host"]))
                ?? headers?.first(where: { $0.key.lowercased() == "host" })?.value
            return TransportConfig(
                type: "ws",
                path: ParsingSupport.nonEmpty(ParsingValue.string(ws["path"])),
                host: host,
                headers: headers
            )

        case "grpc":
            let grpc = ParsingValue.dictionary(stream["grpcsettings"]) ?? [:]
            return TransportConfig(
                type: "grpc",
                serviceName: ParsingSupport.nonEmpty(ParsingValue.string(grpc["servicename"]))
            )

        case "httpupgrade":
            let hu = ParsingValue.dictionary(stream["httpupgradesettings"]) ?? [:]
            let headers = stringMap(hu["headers"])
            let host = ParsingSupport.nonEmpty(ParsingValue.string(hu["host"]))
                ?? headers?.first(where: { $0.key.lowercased() == "host" })?.value
            return TransportConfig(
                type: "httpupgrade",
                path: ParsingSupport.nonEmpty(ParsingValue.string(hu["path"])),
                host: host,
                headers: headers
            )

        case "xhttp":
            let xh = ParsingValue.dictionary(stream["xhttpsettings"])
                ?? ParsingValue.dictionary(stream["splithttpsettings"])
                ?? [:]
            let headers = stringMap(xh["headers"])
            let extraJSON = xh["extra"].flatMap { ParsingValue.jsonString($0) }
            return TransportConfig(
                type: "xhttp",
                path: ParsingSupport.nonEmpty(ParsingValue.string(xh["path"])),
                host: ParsingSupport.nonEmpty(ParsingValue.string(xh["host"])),
                headers: headers,
                xhttpMode: ParsingSupport.nonEmpty(ParsingValue.string(xh["mode"])),
                xhttpExtraJSON: extraJSON
            )

        case "http":
            let http = ParsingValue.dictionary(stream["httpsettings"]) ?? [:]
            let host = ParsingValue.stringArray(http["host"])?.first
            return TransportConfig(
                type: "http",
                path: ParsingSupport.nonEmpty(ParsingValue.string(http["path"])),
                host: host
            )

        default:
            return nil
        }
    }

    /// Maps Xray-specific fingerprint aliases (e.g. `hellosafari_16_0`) onto sing-box uTLS names.
    static func normalizeFingerprint(_ raw: String?) -> String? {
        guard let value = ParsingSupport.nonEmpty(raw)?.lowercased() else { return nil }
        let valid: Set<String> = [
            "chrome", "firefox", "edge", "safari", "360", "qq", "ios", "android", "random", "randomized",
        ]
        if valid.contains(value) { return value }
        if value.contains("safari") { return "safari" }
        if value.contains("firefox") { return "firefox" }
        if value.contains("edge") { return "edge" }
        if value.contains("ios") { return "ios" }
        if value.contains("android") { return "android" }
        if value.contains("chrome") { return "chrome" }
        if value.contains("random") { return "randomized" }
        return "chrome"
    }

    private static func stringMap(_ value: Any?) -> [String: String]? {
        guard let raw = ParsingValue.rawDictionary(value) else { return nil }
        var out: [String: String] = [:]
        for (k, v) in raw {
            if let s = ParsingSupport.nonEmpty(ParsingValue.string(v)) {
                out[k] = s
            }
        }
        return out.isEmpty ? nil : out
    }

    private static func resolveName(
        remarks: String?,
        tag: String?,
        prefix: String?,
        ordinal: Int,
        proto: ProxyProtocol,
        server: String,
        port: Int
    ) -> String {
        if let remarks = ParsingSupport.nonEmpty(remarks) {
            if let tag, tag.lowercased() != "proxy", !remarks.contains(tag) {
                return "\(remarks) (\(tag))"
            }
            return remarks
        }
        if let tag = ParsingSupport.nonEmpty(tag), tag.lowercased() != "proxy" {
            return tag
        }
        if let prefix = ParsingSupport.nonEmpty(prefix) {
            return "\(prefix) \(ordinal)"
        }
        return "\(proto.rawValue.uppercased()) \(server):\(port)"
    }
}
