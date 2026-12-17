import Foundation
import Yams

/// Parses Clash / Mihomo YAML proxy definitions.
public enum ClashYAMLParser {
    public static func parse(_ yaml: String, defaultNamePrefix: String? = nil) -> [ServerNode] {
        parse(yaml: yaml, defaultNamePrefix: defaultNamePrefix)
    }

    public static func parse(yaml: String, defaultNamePrefix: String? = nil) -> [ServerNode] {
        guard let proxies = extractProxies(from: yaml) else { return [] }
        var nodes: [ServerNode] = []
        for (index, proxy) in proxies.enumerated() {
            if let node = parseProxy(
                proxy,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            ) {
                nodes.append(node)
            }
        }
        return nodes
    }

    public static func looksLikeClashYAML(_ yaml: String) -> Bool {
        extractProxies(from: yaml) != nil
    }

    /// Returns raw proxy dictionaries (original key casing preserved), or nil
    /// when the document is not a Clash-style YAML with a `proxies` array.
    static func extractProxies(from yaml: String) -> [[String: Any]]? {
        guard let loaded = try? Yams.load(yaml: yaml),
              let root = ParsingValue.rawDictionary(loaded) else {
            return nil
        }

        var proxiesValue: Any? = nil
        for (key, value) in root where ParsingValue.normalizedKey(key) == "proxies" {
            proxiesValue = value
            break
        }
        guard let array = proxiesValue as? [Any] else { return nil }
        return array.compactMap { ParsingValue.rawDictionary($0) }
    }

    // MARK: - Dispatch

    private static func parseProxy(
        _ rawProxy: [String: Any],
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let proxy = ParsingValue.dictionary(rawProxy) ?? [:]
        guard let rawType = ParsingValue.string(proxy["type"]),
              let type = ParsingSupport.nonEmpty(rawType)?.lowercased() else {
            return nil
        }
        let normalizedType = ParsingValue.normalizedKey(type)

        guard let rawServer = ParsingValue.string(proxy["server"]),
              let port = ParsingValue.int(proxy["port"]) else {
            return nil
        }
        let server = rawServer.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = ParsingSupport.nonEmpty(ParsingValue.string(proxy["name"]))

        switch normalizedType {
        case "vless":
            return parseVLESS(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "vmess":
            return parseVMess(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "trojan":
            return parseTrojan(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "ss", "shadowsocks":
            return parseShadowsocks(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "shadowtls":
            return parseShadowTLS(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "hysteria2", "hy2":
            return parseHysteria2(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "hysteria":
            return parseHysteria(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "tuic":
            return parseTUIC(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "anytls":
            return parseAnyTLS(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "wireguard", "amneziawg":
            return parseWireGuard(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix,
                forceAmnezia: normalizedType == "amneziawg"
            )
        case "socks5", "socks":
            return parseSOCKS(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        case "http", "https":
            return parseHTTP(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix,
                forceTLS: normalizedType == "https"
            )
        case "ssh":
            return parseSSH(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix
            )
        default:
            return nil
        }
    }

    // MARK: - VLESS

    private static func parseVLESS(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .vless,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .vless,
            server: server,
            port: port,
            uuid: ParsingSupport.nonEmpty(ParsingValue.string(proxy["uuid"])),
            flow: ParsingSupport.nonEmpty(ParsingValue.string(proxy["flow"])),
            packetEncoding: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["packetencoding"])
            ),
            tls: clashTLS(proxy, impliedEnabled: false),
            transport: clashTransport(proxy)
        )
    }

    // MARK: - VMess

    private static func parseVMess(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let security = ParsingValue.string(proxy["security"])?.lowercased()
        var method = ParsingSupport.nonEmpty(
            ParsingValue.string(proxy["cipher"])
                ?? ParsingValue.string(proxy["scy"])
        )
        if method == nil,
           let security,
           !["tls", "reality", "none", "true", "false"].contains(security) {
            method = security
        }

        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .vmess,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .vmess,
            server: server,
            port: port,
            uuid: ParsingSupport.nonEmpty(ParsingValue.string(proxy["uuid"])),
            method: method,
            alterId: ParsingValue.int(proxy["alterid"]) ?? ParsingValue.int(proxy["aid"]),
            packetEncoding: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["packetencoding"])
            ),
            tls: clashTLS(proxy, impliedEnabled: false),
            transport: clashTransport(proxy)
        )
    }

    // MARK: - Trojan

    private static func parseTrojan(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .trojan,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .trojan,
            server: server,
            port: port,
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            flow: ParsingSupport.nonEmpty(ParsingValue.string(proxy["flow"])),
            tls: clashTLS(proxy, impliedEnabled: true),
            transport: clashTransport(proxy)
        )
    }

    // MARK: - Shadowsocks / ShadowTLS

    private static func parseShadowsocks(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let pluginRaw = ParsingSupport.nonEmpty(ParsingValue.string(proxy["plugin"]))
        let pluginComponents = splitPlugin(pluginRaw)
        let pluginName = pluginComponents.name

        if let pluginName,
           ParsingValue.normalizedKey(pluginName) == "shadowtls" {
            return parseShadowTLSPlugin(
                proxy,
                server: server,
                port: port,
                rawName: rawName,
                index: index,
                defaultNamePrefix: defaultNamePrefix,
                pluginName: pluginName,
                inlinePluginOpts: pluginComponents.options
            )
        }

        let serializedOptions = ParsingValue.semicolonEncodedOptions(proxy["pluginopts"])
        let combinedOptions: String?
        if let inline = pluginComponents.options, let serializedOptions {
            combinedOptions = "\(inline);\(serializedOptions)"
        } else {
            combinedOptions = pluginComponents.options ?? serializedOptions
        }

        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .shadowsocks,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .shadowsocks,
            server: server,
            port: port,
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            method: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["cipher"]) ?? ParsingValue.string(proxy["method"])
            ),
            plugin: pluginName,
            pluginOpts: combinedOptions
        )
    }

    private static func parseShadowTLS(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        parseShadowTLSNode(
            proxy,
            server: server,
            port: port,
            rawName: rawName,
            index: index,
            defaultNamePrefix: defaultNamePrefix,
            method: ParsingSupport.nonEmpty(ParsingValue.string(proxy["cipher"])),
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            plugin: nil,
            pluginOpts: ParsingValue.semicolonEncodedOptions(proxy["pluginopts"]),
            version: ParsingValue.int(proxy["version"]) ?? 3,
            extraServerName: ParsingSupport.nonEmpty(ParsingValue.string(proxy["sni"]))
        )
    }

    private static func parseShadowTLSPlugin(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?,
        pluginName: String,
        inlinePluginOpts: String?
    ) -> ServerNode? {
        let optionsDictionary = ParsingValue.dictionary(proxy["pluginopts"])
        let serialized = ParsingValue.semicolonEncodedOptions(proxy["pluginopts"])
        let combinedOptions: String?
        if let inlinePluginOpts, let serialized {
            combinedOptions = "\(inlinePluginOpts);\(serialized)"
        } else {
            combinedOptions = inlinePluginOpts ?? serialized
        }

        let version = ParsingValue.int(optionsDictionary?["version"])
            ?? parseInlineOptionInt("version", from: inlinePluginOpts)
            ?? 3
        let pluginHost = ParsingSupport.nonEmpty(ParsingValue.string(optionsDictionary?["host"]))
            ?? ParsingSupport.nonEmpty(ParsingValue.string(optionsDictionary?["sni"]))
            ?? parseInlineOption("host", from: inlinePluginOpts)

        return parseShadowTLSNode(
            proxy,
            server: server,
            port: port,
            rawName: rawName,
            index: index,
            defaultNamePrefix: defaultNamePrefix,
            method: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["cipher"]) ?? ParsingValue.string(proxy["method"])
            ),
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            plugin: pluginName,
            pluginOpts: combinedOptions,
            version: version,
            extraServerName: pluginHost
        )
    }

    private static func parseShadowTLSNode(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?,
        method: String?,
        password: String?,
        plugin: String?,
        pluginOpts: String?,
        version: Int,
        extraServerName: String?
    ) -> ServerNode? {
        let baseTLS = clashTLS(proxy, impliedEnabled: true)
        let tls = TLSConfig(
            enabled: true,
            serverName: baseTLS?.serverName ?? extraServerName,
            insecure: baseTLS?.insecure ?? false,
            alpn: baseTLS?.alpn,
            fingerprint: baseTLS?.fingerprint,
            realityPublicKey: baseTLS?.realityPublicKey,
            realityShortID: baseTLS?.realityShortID,
            realityMLKEM768: baseTLS?.realityMLKEM768
        )
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .shadowtls,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .shadowtls,
            server: server,
            port: port,
            password: password,
            method: method,
            plugin: plugin,
            pluginOpts: pluginOpts,
            shadowTLSVersion: version,
            tls: tls,
            detourNodeKey: ParsingSupport.nonEmpty(ParsingValue.string(proxy["detour"]))
        )
    }

    // MARK: - Hysteria2 / Hysteria

    private static func parseHysteria2(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        var obfsType = ParsingSupport.nonEmpty(ParsingValue.string(proxy["obfs"]))
        var obfsPassword = ParsingSupport.nonEmpty(
            ParsingValue.string(proxy["obfspassword"])
        )
        if let obfsDictionary = ParsingValue.dictionary(proxy["obfs"]) {
            obfsType = ParsingSupport.nonEmpty(ParsingValue.string(obfsDictionary["type"]))
            obfsPassword = obfsPassword
                ?? ParsingSupport.nonEmpty(ParsingValue.string(obfsDictionary["password"]))
        }

        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .hysteria2,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .hysteria2,
            server: server,
            port: port,
            password: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["password"]) ?? ParsingValue.string(proxy["auth"])
            ),
            obfsType: obfsType,
            obfsPassword: obfsPassword,
            upMbps: ParsingSupport.parseBandwidthMbps(
                ParsingValue.string(proxy["upmbps"]) ?? ParsingValue.string(proxy["up"])
            ),
            downMbps: ParsingSupport.parseBandwidthMbps(
                ParsingValue.string(proxy["downmbps"]) ?? ParsingValue.string(proxy["down"])
            ),
            tls: clashTLS(proxy, impliedEnabled: true)
        )
    }

    private static func parseHysteria(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .hysteria,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .hysteria,
            server: server,
            port: port,
            password: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["authstr"])
                    ?? ParsingValue.string(proxy["auth"])
            ),
            obfsType: ParsingSupport.nonEmpty(ParsingValue.string(proxy["obfs"])),
            obfsPassword: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["obfspassword"])
                    ?? ParsingValue.string(proxy["obfsstr"])
            ),
            upMbps: ParsingSupport.parseBandwidthMbps(
                ParsingValue.string(proxy["upmbps"]) ?? ParsingValue.string(proxy["up"])
            ),
            downMbps: ParsingSupport.parseBandwidthMbps(
                ParsingValue.string(proxy["downmbps"]) ?? ParsingValue.string(proxy["down"])
            ),
            tls: clashTLS(proxy, impliedEnabled: true)
        )
    }

    // MARK: - TUIC / AnyTLS

    private static func parseTUIC(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .tuic,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .tuic,
            server: server,
            port: port,
            uuid: ParsingSupport.nonEmpty(ParsingValue.string(proxy["uuid"])),
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            congestionControl: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["congestioncontroller"])
                    ?? ParsingValue.string(proxy["congestioncontrol"])
            ),
            udpRelayMode: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["udprelaymode"])
            ),
            tls: clashTLS(proxy, impliedEnabled: true)
        )
    }

    private static func parseAnyTLS(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .anytls,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .anytls,
            server: server,
            port: port,
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            tls: clashTLS(proxy, impliedEnabled: true)
        )
    }

    // MARK: - WireGuard / AmneziaWG

    private static func parseWireGuard(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?,
        forceAmnezia: Bool
    ) -> ServerNode? {
        guard let privateKey = ParsingSupport.nonEmpty(ParsingValue.string(proxy["privatekey"])),
              let publicKey = ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["publickey"])
                    ?? ParsingValue.string(proxy["peerpublickey"])
              ) else {
            return nil
        }

        var addresses: [String] = []
        for key in ["address", "addresses", "localaddress", "ip", "ipv6"] {
            if let values = ParsingValue.stringArray(proxy[key]) {
                addresses.append(contentsOf: values)
            }
        }

        let awgNested = ParsingValue.dictionary(proxy["amneziawgoption"])
            ?? ParsingValue.dictionary(proxy["amneziawg"])
            ?? ParsingValue.dictionary(proxy["awgoption"])
        let awgOptionPresent = awgNested != nil

        func awgValue(_ key: String) -> Any? {
            awgNested?[key] ?? proxy[key]
        }

        let wireGuard = WireGuardConfig(
            privateKey: privateKey,
            peerPublicKey: publicKey,
            preSharedKey: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["presharedkey"])
                    ?? ParsingValue.string(proxy["psk"])
            ),
            localAddresses: addresses,
            mtu: ParsingValue.int(proxy["mtu"]),
            reserved: ParsingSupport.byteList(from: proxy["reserved"]),
            jc: ParsingValue.int(awgValue("jc")),
            jmin: ParsingValue.int(awgValue("jmin")),
            jmax: ParsingValue.int(awgValue("jmax")),
            s1: ParsingValue.int(awgValue("s1")),
            s2: ParsingValue.int(awgValue("s2")),
            s3: ParsingValue.int(awgValue("s3")),
            s4: ParsingValue.int(awgValue("s4")),
            h1: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("h1"))),
            h2: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("h2"))),
            h3: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("h3"))),
            h4: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("h4"))),
            i1: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("i1"))),
            i2: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("i2"))),
            i3: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("i3"))),
            i4: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("i4"))),
            i5: ParsingSupport.nonEmpty(ParsingValue.string(awgValue("i5")))
        )

        let proto: ProxyProtocol = forceAmnezia || awgOptionPresent || wireGuard.isAmneziaWG
            ? .amneziawg
            : .wireguard
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: proto,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: proto,
            server: server,
            port: port,
            wireGuard: wireGuard
        )
    }

    // MARK: - SOCKS / HTTP / SSH

    private static func parseSOCKS(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .socks,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .socks,
            server: server,
            port: port,
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            username: ParsingSupport.nonEmpty(ParsingValue.string(proxy["username"])),
            tls: clashTLS(proxy, impliedEnabled: false)
        )
    }

    private static func parseHTTP(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?,
        forceTLS: Bool
    ) -> ServerNode? {
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .http,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .http,
            server: server,
            port: port,
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            username: ParsingSupport.nonEmpty(ParsingValue.string(proxy["username"])),
            tls: clashTLS(
                proxy,
                impliedEnabled: forceTLS,
                defaultServerName: forceTLS ? server : nil
            )
        )
    }

    private static func parseSSH(
        _ proxy: [String: Any],
        server: String,
        port: Int,
        rawName: String?,
        index: Int,
        defaultNamePrefix: String?
    ) -> ServerNode? {
        let name = resolvedName(
            rawName: rawName,
            prefix: defaultNamePrefix,
            index: index,
            proto: .ssh,
            server: server,
            port: port
        )
        return ServerNode(
            name: name,
            proto: .ssh,
            server: server,
            port: port,
            password: ParsingSupport.nonEmpty(ParsingValue.string(proxy["password"])),
            username: ParsingSupport.nonEmpty(ParsingValue.string(proxy["username"])),
            privateKey: ParsingSupport.nonEmpty(
                ParsingValue.string(proxy["privatekey"])
            )
        )
    }

    // MARK: - TLS

    private static func clashTLS(
        _ proxy: [String: Any],
        impliedEnabled: Bool,
        defaultServerName: String? = nil
    ) -> TLSConfig? {
        let tlsValue = proxy["tls"]
        let tlsBool = ParsingValue.bool(tlsValue)
        let tlsString = ParsingValue.string(tlsValue)?.lowercased()
        let security = ParsingValue.string(proxy["security"])?.lowercased()
        let reality = ParsingValue.dictionary(proxy["realityopts"])
            ?? ParsingValue.dictionary(proxy["reality"])

        let realityPublicKey = ParsingSupport.nonEmpty(
            ParsingValue.string(reality?["publickey"])
                ?? ParsingValue.string(proxy["pbk"])
        )
        let realityShortID = ParsingSupport.nonEmpty(
            ParsingValue.string(reality?["shortid"])
                ?? ParsingValue.string(proxy["sid"])
        )
        let realityMLKEM = ParsingSupport.nonEmpty(
            ParsingValue.string(reality?["mlkem768"])
                ?? ParsingValue.string(reality?["pqv"])
                ?? ParsingValue.string(proxy["mlkem768"])
                ?? ParsingValue.string(proxy["pqv"])
        )
        let realityEnabled = reality != nil
            || security == "reality"
            || realityPublicKey != nil

        let enabled = impliedEnabled
            || tlsBool == true
            || tlsString == "tls"
            || tlsString == "reality"
            || tlsString == "true"
            || security == "tls"
            || security == "reality"
            || realityEnabled
        guard enabled else { return nil }

        let serverName = ParsingSupport.nonEmpty(
            ParsingValue.string(proxy["servername"])
                ?? ParsingValue.string(proxy["sni"])
                ?? ParsingValue.string(proxy["peer"])
        ) ?? defaultServerName
        let insecure = ParsingValue.bool(proxy["skipcertverify"])
            ?? ParsingValue.bool(proxy["allowinsecure"])
            ?? ParsingValue.bool(proxy["insecure"])
            ?? false
        let fingerprint = ParsingSupport.nonEmpty(
            ParsingValue.string(proxy["clientfingerprint"])
                ?? ParsingValue.string(proxy["fingerprint"])
                ?? ParsingValue.string(proxy["fp"])
        )

        return TLSConfig(
            enabled: true,
            serverName: serverName,
            insecure: insecure,
            alpn: ParsingValue.stringArray(proxy["alpn"]),
            fingerprint: fingerprint,
            realityPublicKey: realityPublicKey,
            realityShortID: realityShortID,
            realityMLKEM768: realityMLKEM
        )
    }

    // MARK: - Transport

    private static func clashTransport(_ proxy: [String: Any]) -> TransportConfig? {
        let networkString = ParsingSupport.nonEmpty(ParsingValue.string(proxy["network"]))
        let wsOptions = ParsingValue.dictionary(proxy["wsopts"])
        let grpcOptions = ParsingValue.dictionary(proxy["grpcopts"])
        let httpOptions = ParsingValue.dictionary(proxy["httpopts"])
            ?? ParsingValue.dictionary(proxy["h2opts"])
        let httpUpgradeOptions = ParsingValue.dictionary(proxy["httpupgradeopts"])
        let xhttpOptions = ParsingValue.dictionary(proxy["xhttpopts"])
            ?? ParsingValue.dictionary(proxy["splithttpopts"])

        var type: String? = nil
        if let networkString {
            type = ParsingSupport.normalizeTransportType(networkString)
        } else if wsOptions != nil || proxy["wspath"] != nil {
            type = "ws"
        } else if grpcOptions != nil {
            type = "grpc"
        } else if httpOptions != nil {
            type = "http"
        } else if httpUpgradeOptions != nil {
            type = "httpupgrade"
        } else if xhttpOptions != nil {
            type = "xhttp"
        }
        guard let transportType = type else { return nil }

        let options: [String: Any]?
        switch transportType {
        case "ws":
            options = wsOptions
        case "grpc":
            options = grpcOptions
        case "http":
            options = httpOptions
        case "httpupgrade":
            options = httpUpgradeOptions
        case "xhttp":
            options = xhttpOptions
        default:
            options = nil
        }

        var path = ParsingSupport.nonEmpty(firstString(options?["path"]))
        if path == nil, transportType == "ws" {
            path = ParsingSupport.nonEmpty(ParsingValue.string(proxy["wspath"]))
        }

        var headers = headersDictionary(options?["headers"])
        if headers == nil, transportType == "ws" {
            headers = headersDictionary(proxy["wsheaders"])
        }

        var host = ParsingSupport.nonEmpty(firstString(options?["host"]))
        if host == nil, let headers {
            host = headers.first(where: { $0.key.lowercased() == "host" })?.value
        }

        let serviceName = ParsingSupport.nonEmpty(
            ParsingValue.string(options?["grpcservicename"])
                ?? ParsingValue.string(options?["servicename"])
        )

        var xhttpMode: String? = nil
        var xhttpExtraJSON: String? = nil
        if transportType == "xhttp" {
            xhttpMode = ParsingSupport.nonEmpty(
                ParsingValue.string(options?["mode"]) ?? ParsingValue.string(proxy["mode"])
            )
            xhttpExtraJSON = ParsingValue.jsonString(options?["extra"] ?? proxy["extra"])
        }

        return TransportConfig(
            type: transportType,
            path: path,
            host: host,
            serviceName: serviceName,
            headers: headers,
            xhttpMode: xhttpMode,
            xhttpExtraJSON: xhttpExtraJSON
        )
    }

    private static func headersDictionary(_ value: Any?) -> [String: String]? {
        guard let raw = ParsingValue.rawDictionary(value) else { return nil }
        var result: [String: String] = [:]
        for (key, item) in raw {
            if let array = item as? [Any] {
                let joined = array.compactMap { ParsingValue.string($0) }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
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
                   ParsingSupport.nonEmpty(string) != nil {
                    return string
                }
            }
            return nil
        }
        return ParsingValue.string(value)
    }

    // MARK: - Naming / Plugin Helpers

    private static func resolvedName(
        rawName: String?,
        prefix: String?,
        index: Int,
        proto: ProxyProtocol,
        server: String,
        port: Int
    ) -> String {
        if let rawName = ParsingSupport.nonEmpty(rawName) {
            return rawName
        }
        return ParsingSupport.fallbackNodeName(
            prefix: prefix,
            index: index,
            proto: proto,
            server: server,
            port: port
        )
    }

    private static func splitPlugin(_ raw: String?) -> (name: String?, options: String?) {
        guard let raw = ParsingSupport.nonEmpty(raw) else { return (nil, nil) }
        let parts = raw.split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let name = ParsingSupport.nonEmpty(parts.first ?? "")
        let options = parts.count > 1
            ? ParsingSupport.nonEmpty(parts.dropFirst().filter { !$0.isEmpty }.joined(separator: ";"))
            : nil
        return (name, options)
    }

    private static func parseInlineOption(_ key: String, from raw: String?) -> String? {
        guard let raw = ParsingSupport.nonEmpty(raw) else { return nil }
        for part in raw.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2,
                  ParsingValue.normalizedKey(String(pair[0])) == ParsingValue.normalizedKey(key) else {
                continue
            }
            return ParsingSupport.nonEmpty(String(pair[1]))
        }
        return nil
    }

    private static func parseInlineOptionInt(_ key: String, from raw: String?) -> Int? {
        guard let value = parseInlineOption(key, from: raw) else { return nil }
        return Int(value)
    }
}
