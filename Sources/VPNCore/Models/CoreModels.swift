import Foundation

public enum CoreMemoryPolicy {
    public static func clampedMemoryLimitMB(_ value: Int) -> Int {
        min(max(value, 32), 512)
    }

    public static func clampedGOGC(_ value: Int) -> Int {
        min(max(value, 10), 200)
    }

    public static func softGoMemoryLimitMiB(for memoryLimitMB: Int) -> Int {
        let clamped = clampedMemoryLimitMB(memoryLimitMB)
        return min(clamped, max(24, Int(Double(clamped) * 0.75)))
    }

    public static func goMemoryLimitMiB(for memoryLimitMB: Int) -> Int {
        softGoMemoryLimitMiB(for: memoryLimitMB)
    }
}

// MARK: - Protocols & Server Node

public enum ProxyProtocol: String, Codable, CaseIterable, Sendable {
    case vless
    case vmess
    case trojan
    case shadowsocks
    case shadowtls
    case hysteria2
    case hysteria
    case tuic
    case anytls
    case masque
    case wireguard
    case amneziawg
    case ssh
    case socks
    case http
    case rawSingBox // passthrough for raw sing-box JSON outbound/endpoint

    public var isEndpoint: Bool {
        switch self {
        case .wireguard, .amneziawg:
            return true
        default:
            return false
        }
    }
}

public struct TLSConfig: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var serverName: String?
    public var insecure: Bool
    public var alpn: [String]?
    public var fingerprint: String? // uTLS fingerprint: chrome, firefox, safari, random, etc.
    public var realityPublicKey: String?
    public var realityShortID: String?
    public var realityMLKEM768: String? // PQ Reality if present

    public init(
        enabled: Bool = false,
        serverName: String? = nil,
        insecure: Bool = false,
        alpn: [String]? = nil,
        fingerprint: String? = nil,
        realityPublicKey: String? = nil,
        realityShortID: String? = nil,
        realityMLKEM768: String? = nil
    ) {
        self.enabled = enabled
        self.serverName = serverName
        self.insecure = insecure
        self.alpn = alpn
        self.fingerprint = fingerprint
        self.realityPublicKey = realityPublicKey
        self.realityShortID = realityShortID
        self.realityMLKEM768 = realityMLKEM768
    }
}

public struct TransportConfig: Codable, Hashable, Sendable {
    /// "tcp", "ws", "grpc", "http", "httpupgrade", "xhttp"
    public var type: String
    public var path: String?
    public var host: String?
    public var serviceName: String?
    public var headers: [String: String]?
    /// XHTTP / SplitHTTP specific mode: "auto", "packet-up", "stream-up", "stream-one"
    public var xhttpMode: String?
    /// Optional raw JSON string for XHTTP `extra` object
    public var xhttpExtraJSON: String?

    public init(
        type: String = "tcp",
        path: String? = nil,
        host: String? = nil,
        serviceName: String? = nil,
        headers: [String: String]? = nil,
        xhttpMode: String? = nil,
        xhttpExtraJSON: String? = nil
    ) {
        self.type = type
        self.path = path
        self.host = host
        self.serviceName = serviceName
        self.headers = headers
        self.xhttpMode = xhttpMode
        self.xhttpExtraJSON = xhttpExtraJSON
    }
}

public struct WireGuardConfig: Codable, Hashable, Sendable {
    public var privateKey: String
    public var peerPublicKey: String
    public var preSharedKey: String?
    public var localAddresses: [String]
    public var mtu: Int?
    public var reserved: [Int]?
    // AmneziaWG (AWG 1.5 / 2.0 / 3.x) obfuscation parameters
    public var jc: Int?
    public var jmin: Int?
    public var jmax: Int?
    public var s1: Int?
    public var s2: Int?
    public var s3: Int?
    public var s4: Int?
    public var h1: String?
    public var h2: String?
    public var h3: String?
    public var h4: String?
    public var i1: String?
    public var i2: String?
    public var i3: String?
    public var i4: String?
    public var i5: String?

    public init(
        privateKey: String,
        peerPublicKey: String,
        preSharedKey: String? = nil,
        localAddresses: [String],
        mtu: Int? = nil,
        reserved: [Int]? = nil,
        jc: Int? = nil,
        jmin: Int? = nil,
        jmax: Int? = nil,
        s1: Int? = nil,
        s2: Int? = nil,
        s3: Int? = nil,
        s4: Int? = nil,
        h1: String? = nil,
        h2: String? = nil,
        h3: String? = nil,
        h4: String? = nil,
        i1: String? = nil,
        i2: String? = nil,
        i3: String? = nil,
        i4: String? = nil,
        i5: String? = nil
    ) {
        self.privateKey = privateKey
        self.peerPublicKey = peerPublicKey
        self.preSharedKey = preSharedKey
        self.localAddresses = localAddresses
        self.mtu = mtu
        self.reserved = reserved
        self.jc = jc
        self.jmin = jmin
        self.jmax = jmax
        self.s1 = s1
        self.s2 = s2
        self.s3 = s3
        self.s4 = s4
        self.h1 = h1
        self.h2 = h2
        self.h3 = h3
        self.h4 = h4
        self.i1 = i1
        self.i2 = i2
        self.i3 = i3
        self.i4 = i4
        self.i5 = i5
    }

    public var isAmneziaWG: Bool {
        jc != nil || jmin != nil || jmax != nil || s1 != nil || s2 != nil || s3 != nil || s4 != nil
            || h1 != nil || h2 != nil || h3 != nil || h4 != nil
            || i1 != nil || i2 != nil || i3 != nil || i4 != nil || i5 != nil
    }
}

public struct ServerNode: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Deterministic key used by routing rules to survive subscription refreshes.
    public var nodeKey: String
    public var name: String
    /// Name stripped of dynamic load/ping/quota counters like `[Load: 48%]`, `120ms`, `50GB`.
    public var strippedName: String
    public var proto: ProxyProtocol
    public var server: String
    public var port: Int

    // Auth / credentials
    public var uuid: String?
    public var password: String?
    public var username: String?
    public var method: String?       // Shadowsocks cipher or VMess security
    public var flow: String?         // VLESS flow e.g. xtls-rprx-vision
    public var alterId: Int?         // VMess alterId
    public var packetEncoding: String?

    // Hysteria / TUIC / AnyTLS / Shadowsocks plugin / ShadowTLS / MASQUE / SSH
    public var obfsType: String?
    public var obfsPassword: String?
    public var upMbps: Int?
    public var downMbps: Int?
    public var congestionControl: String?
    public var udpRelayMode: String?
    public var plugin: String?
    public var pluginOpts: String?
    public var shadowTLSVersion: Int?
    public var privateKey: String?   // SSH or MASQUE

    public var tls: TLSConfig?
    public var transport: TransportConfig?
    public var wireGuard: WireGuardConfig?
    /// Optional raw sing-box JSON dictionary string for passthrough or exotic protocols (e.g. MASQUE).
    public var rawSingBoxJSON: String?
    /// Optional detour tag / nodeKey for chaining.
    public var detourNodeKey: String?
    /// Original URI if imported from link.
    public var sourceURI: String?

    public init(
        id: UUID = UUID(),
        nodeKey: String = "",
        name: String,
        strippedName: String? = nil,
        proto: ProxyProtocol,
        server: String,
        port: Int,
        uuid: String? = nil,
        password: String? = nil,
        username: String? = nil,
        method: String? = nil,
        flow: String? = nil,
        alterId: Int? = nil,
        packetEncoding: String? = nil,
        obfsType: String? = nil,
        obfsPassword: String? = nil,
        upMbps: Int? = nil,
        downMbps: Int? = nil,
        congestionControl: String? = nil,
        udpRelayMode: String? = nil,
        plugin: String? = nil,
        pluginOpts: String? = nil,
        shadowTLSVersion: Int? = nil,
        privateKey: String? = nil,
        tls: TLSConfig? = nil,
        transport: TransportConfig? = nil,
        wireGuard: WireGuardConfig? = nil,
        rawSingBoxJSON: String? = nil,
        detourNodeKey: String? = nil,
        sourceURI: String? = nil
    ) {
        self.id = id
        self.name = name
        let clean = strippedName ?? ServerNode.stripDynamicCounters(from: name)
        self.strippedName = clean
        self.proto = proto
        self.server = server
        self.port = port
        self.nodeKey = nodeKey.isEmpty ? ServerNode.makeNodeKey(proto: proto, server: server, port: port, strippedName: clean) : nodeKey
        self.uuid = uuid
        self.password = password
        self.username = username
        self.method = method
        self.flow = flow
        self.alterId = alterId
        self.packetEncoding = packetEncoding
        self.obfsType = obfsType
        self.obfsPassword = obfsPassword
        self.upMbps = upMbps
        self.downMbps = downMbps
        self.congestionControl = congestionControl
        self.udpRelayMode = udpRelayMode
        self.plugin = plugin
        self.pluginOpts = pluginOpts
        self.shadowTLSVersion = shadowTLSVersion
        self.privateKey = privateKey
        self.tls = tls
        self.transport = transport
        self.wireGuard = wireGuard
        self.rawSingBoxJSON = rawSingBoxJSON
        self.detourNodeKey = detourNodeKey
        self.sourceURI = sourceURI
    }

    // Remove dynamic load/latency/traffic tokens like [Load: 48%], (71%), 123ms, 84.2 GB
    private static let dynamicCounterRegexes: [NSRegularExpression] = [
        #"\[[^\]]*(?:load|ping|ms|%|gb|mb|tb|гб|мб)[^\]]*\]"#,
        #"\([^\)]*(?:load|ping|ms|%|gb|mb|tb|гб|мб)[^\)]*\)"#,
        #"\b\d+(?:\.\d+)?\s*(?:%|ms|gb|mb|tb|гб|мб)\b"#,
    ].compactMap {
        try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
    }

    public static func stripDynamicCounters(from name: String) -> String {
        var s = name
        for regex in dynamicCounterRegexes {
            let range = NSRange(s.startIndex..<s.endIndex, in: s)
            s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
        }
        return s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func makeNodeKey(proto: ProxyProtocol, server: String, port: Int, strippedName: String) -> String {
        let normalizedServer = server.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedName = strippedName.lowercased()
        return "\(proto.rawValue)|\(normalizedServer)|\(port)|\(normalizedName)"
    }

    /// Compares only fields that can affect the compiled core configuration.
    /// Display metadata and transport ids such as `id`, `name`, and `sourceURI`
    /// are intentionally ignored.
    public func hasSameCoreConfiguration(as other: ServerNode) -> Bool {
        nodeKey == other.nodeKey
            && strippedName == other.strippedName
            && proto == other.proto
            && server == other.server
            && port == other.port
            && uuid == other.uuid
            && password == other.password
            && username == other.username
            && method == other.method
            && flow == other.flow
            && alterId == other.alterId
            && packetEncoding == other.packetEncoding
            && obfsType == other.obfsType
            && obfsPassword == other.obfsPassword
            && upMbps == other.upMbps
            && downMbps == other.downMbps
            && congestionControl == other.congestionControl
            && udpRelayMode == other.udpRelayMode
            && plugin == other.plugin
            && pluginOpts == other.pluginOpts
            && shadowTLSVersion == other.shadowTLSVersion
            && privateKey == other.privateKey
            && tls == other.tls
            && transport == other.transport
            && wireGuard == other.wireGuard
            && rawSingBoxJSON == other.rawSingBoxJSON
            && detourNodeKey == other.detourNodeKey
    }
}

// MARK: - Subscriptions & HWID

public enum HWIDMode: String, Codable, CaseIterable, Sendable {
    case stableHMAC        // Default: HMAC-SHA256(IOPlatformUUID, "NativeVPN-hwid-v1") formatted as UUID
    case perDomainHMAC     // Isolated HMAC per subscription host
    case rawPlatformUUID   // Raw IOPlatformUUID (compat fallback)
    case custom            // User-specified custom HWID string
    case disabled          // Do not send x-hwid headers
}

public enum UserAgentPreset: String, Codable, CaseIterable, Sendable {
    case nativeVPN = "NativeVPN/1.0"
    case happ = "Happ/2.0.0"
    case v2rayTun = "v2RayTun/3.0.0"
    case singBox = "sing-box/1.14.0"
    case clashMeta = "clash.meta"
    case custom = "custom"
}

public struct SubscriptionUserInfo: Codable, Hashable, Sendable {
    public var uploadBytes: Int64?
    public var downloadBytes: Int64?
    public var totalBytes: Int64?
    public var expireTimestamp: TimeInterval?

    public init(uploadBytes: Int64? = nil, downloadBytes: Int64? = nil, totalBytes: Int64? = nil, expireTimestamp: TimeInterval? = nil) {
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.totalBytes = totalBytes
        self.expireTimestamp = expireTimestamp
    }

    public var usedBytes: Int64 {
        (uploadBytes ?? 0) + (downloadBytes ?? 0)
    }
}

public struct HWIDResponseStatus: Codable, Hashable, Sendable {
    public var active: Bool?
    public var limit: Int?
    public var maxDevicesReached: Bool
    public var notSupported: Bool

    public init(active: Bool? = nil, limit: Int? = nil, maxDevicesReached: Bool = false, notSupported: Bool = false) {
        self.active = active
        self.limit = limit
        self.maxDevicesReached = maxDevicesReached
        self.notSupported = notSupported
    }
}

public struct Subscription: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var url: String? // nil for local/manual group
    public var enabled: Bool
    public var hwidModeOverride: HWIDMode?
    public var customHWIDOverride: String?
    public var userAgentPreset: UserAgentPreset
    public var customUserAgent: String?
    public var autoUpdateIntervalHours: Int?
    public var lastUpdated: Date?
    public var lastError: String?
    public var webPageURL: String?
    public var supportURL: String?
    public var announce: String?
    public var userInfo: SubscriptionUserInfo?
    public var hwidStatus: HWIDResponseStatus?
    /// Informational dummy nodes stripped from actual proxy list (e.g. "📊 Remaining: 84 GB").
    public var infoNotices: [String]
    public var nodes: [ServerNode]
    /// Selected nodeKey for `subscriptionSelect` selector group.
    public var selectedNodeKey: String?

    public init(
        id: UUID = UUID(),
        name: String,
        url: String? = nil,
        enabled: Bool = true,
        hwidModeOverride: HWIDMode? = nil,
        customHWIDOverride: String? = nil,
        userAgentPreset: UserAgentPreset = .happ,
        customUserAgent: String? = nil,
        autoUpdateIntervalHours: Int? = 24,
        lastUpdated: Date? = nil,
        lastError: String? = nil,
        webPageURL: String? = nil,
        supportURL: String? = nil,
        announce: String? = nil,
        userInfo: SubscriptionUserInfo? = nil,
        hwidStatus: HWIDResponseStatus? = nil,
        infoNotices: [String] = [],
        nodes: [ServerNode] = [],
        selectedNodeKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.enabled = enabled
        self.hwidModeOverride = hwidModeOverride
        self.customHWIDOverride = customHWIDOverride
        self.userAgentPreset = userAgentPreset
        self.customUserAgent = customUserAgent
        self.autoUpdateIntervalHours = autoUpdateIntervalHours
        self.lastUpdated = lastUpdated
        self.lastError = lastError
        self.webPageURL = webPageURL
        self.supportURL = supportURL
        self.announce = announce
        self.userInfo = userInfo
        self.hwidStatus = hwidStatus
        self.infoNotices = infoNotices
        self.nodes = nodes
        self.selectedNodeKey = selectedNodeKey
    }
}

// MARK: - Routing Models

public enum RoutingMode: String, Codable, CaseIterable, Sendable {
    case rule          // Evaluate ordered rules, unmatched -> defaultUnmatchedTarget
    case appOnly       // Only explicit per-app rules go through VPN; everything else direct
    case global        // Everything goes through globalProxy except LAN + explicit direct/block
}

public enum RouteTarget: Codable, Hashable, Sendable {
    case direct
    case block
    case globalProxy
    case subscriptionAuto(subscriptionID: UUID)
    case subscriptionSelect(subscriptionID: UUID)
    case specificServer(subscriptionID: UUID, nodeKey: String, fallbackToSubAuto: Bool)
}

public enum SystemAppPreset: String, Codable, CaseIterable, Sendable {
    case safariWebKit       // Safari + all WKWebView apps (com.apple.WebKit.Networking)
    case urlSessionDaemon   // Background URLSession transfers (/usr/libexec/nsurlsessiond)
    case iCloud             // cloudd + bird
    case appStore           // appstoreagent + storedownloadd

    public var displayName: String {
        switch self {
        case .safariWebKit: return "Safari / WebKit (все WKWebView)"
        case .urlSessionDaemon: return "URLSession Background (nsurlsessiond)"
        case .iCloud: return "iCloud (cloudd / bird)"
        case .appStore: return "App Store (storedownloadd)"
        }
    }

    public var warningMessage: String {
        switch self {
        case .safariWebKit:
            return "macOS направляет сетевой трафик Safari и всех WKWebView-приложений через общий процесс com.apple.WebKit.Networking."
        case .urlSessionDaemon:
            return "Фоновые загрузки системных и сторонних приложений идут через общий nsurlsessiond."
        case .iCloud:
            return "Общие системные демоны синхронизации iCloud."
        case .appStore:
            return "Системные демоны загрузок App Store."
        }
    }

    public var processPathRegexes: [String] {
        switch self {
        case .safariWebKit:
            return [
                #"/com\.apple\.WebKit\.Networking$"#,
                #"^/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari\.app/"#,
                #"^/Applications/Safari\.app/"#,
            ]
        case .urlSessionDaemon:
            return [#"^/usr/libexec/nsurlsessiond$"#]
        case .iCloud:
            return [
                #"^/System/Library/PrivateFrameworks/CloudKitDaemon\.framework/.*/cloudd$"#,
                #"^/System/Library/PrivateFrameworks/CloudDocsDaemon\.framework/.*/bird$"#,
            ]
        case .appStore:
            return [
                #"^/System/Library/PrivateFrameworks/AppStoreDaemon\.framework/.*/appstoreagent$"#,
                #"^/System/Library/PrivateFrameworks/CommerceKit\.framework/.*/storedownloadd$"#,
            ]
        }
    }
}

public enum AppMatchType: Codable, Hashable, Sendable {
    case bundlePrefix(String)      // e.g. "/Applications/Discord.app" -> regex "^/Applications/Discord\.app/"
    case exactPath(String)         // e.g. "/opt/homebrew/bin/curl"
    case processName(String)       // e.g. "curl"
    case systemPreset(SystemAppPreset)
}

public struct AppRule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var enabled: Bool
    public var displayName: String
    public var bundleID: String?
    public var iconPath: String?
    public var matchType: AppMatchType
    public var target: RouteTarget
    /// Optional domain suffixes restricting this app rule (compound App + Domain rule).
    public var domainSuffixes: [String]
    /// Optional helper/daemon executable paths or `.app` bundles routed together with this app.
    public var extraProcessPaths: [String]?

    public init(
        id: UUID = UUID(),
        enabled: Bool = true,
        displayName: String,
        bundleID: String? = nil,
        iconPath: String? = nil,
        matchType: AppMatchType,
        target: RouteTarget,
        domainSuffixes: [String] = [],
        extraProcessPaths: [String]? = nil
    ) {
        self.id = id
        self.enabled = enabled
        self.displayName = displayName
        self.bundleID = bundleID
        self.iconPath = iconPath
        self.matchType = matchType
        self.target = target
        self.domainSuffixes = domainSuffixes
        self.extraProcessPaths = extraProcessPaths
    }

    public var effectiveExtraProcessPaths: [String] {
        extraProcessPaths ?? []
    }
}

public enum HostMatchKind: String, Codable, CaseIterable, Sendable {
    case domain
    case domainSuffix
    case domainKeyword
    case domainRegex
    case ipCIDR
    case port
    case ruleSet
}

public struct HostRule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var enabled: Bool
    public var name: String
    public var matchKind: HostMatchKind
    public var values: [String]
    public var target: RouteTarget

    public init(
        id: UUID = UUID(),
        enabled: Bool = true,
        name: String,
        matchKind: HostMatchKind,
        values: [String],
        target: RouteTarget
    ) {
        self.id = id
        self.enabled = enabled
        self.name = name
        self.matchKind = matchKind
        self.values = values
        self.target = target
    }
}

public struct RuleSetDefinition: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var tag: String
    public var displayName: String
    public var remoteURL: String
    public var localFileName: String?
    public var enabled: Bool
    /// Target applied automatically when this rule set is enabled and not overridden by an explicit HostRule.
    public var target: RouteTarget?

    public init(
        id: UUID = UUID(),
        tag: String,
        displayName: String,
        remoteURL: String,
        localFileName: String? = nil,
        enabled: Bool = false,
        target: RouteTarget? = nil
    ) {
        self.id = id
        self.tag = tag
        self.displayName = displayName
        self.remoteURL = remoteURL
        self.localFileName = localFileName
        self.enabled = enabled
        self.target = target
    }

    public var effectiveTarget: RouteTarget {
        if let target { return target }
        let lower = tag.lowercased()
        if lower == "roscomvpn-geoblock-ru" {
            return .globalProxy
        }
        if lower.contains("ads") {
            return .block
        }
        if lower == "roscomvpn-direct"
            || lower == "roscomvpn-whitelist"
            || lower == "roscomvpn-whitelist-ip"
            || lower == "roscomvpn-torrent"
            || lower == "roscomvpn-push"
            || lower == "roscomvpn-ru"
            || lower.hasSuffix("-ru")
            || lower.hasSuffix("-cn")
            || lower.hasSuffix("-ir") {
            return .direct
        }
        return .globalProxy
    }
}

// MARK: - DNS & App Settings

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case auto
    case en
    case ru
    case zhHans = "zh-Hans"
    case fa
}

public enum AppAppearance: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark
}

public enum TunnelMode: String, Codable, CaseIterable, Sendable {
    case tun           // Privileged daemon with dual-stack utun + per-app
    case systemProxy   // Unprivileged mixed proxy (127.0.0.1) + macOS System Proxy
}

public enum ServerSortOrder: String, Codable, CaseIterable, Sendable {
    case original
    case pingAsc
    case nameAsc
    case nameDesc
    case proto
}

public struct DNSConfig: Codable, Hashable, Sendable {
    public var enableFakeIP: Bool
    public var directDNSServer: String   // e.g. "local" or "77.88.8.8"
    public var remoteDNSServer: String   // e.g. "https://1.1.1.1/dns-query"
    public var bootstrapDNS: String      // e.g. "1.1.1.1" or "local"
    public var fakeIPBypassDomains: [String]

    public init(
        enableFakeIP: Bool = true,
        directDNSServer: String = "local",
        remoteDNSServer: String = "https://1.1.1.1/dns-query",
        bootstrapDNS: String = "local",
        fakeIPBypassDomains: [String] = [
            "local",
            "lan",
            "captive.apple.com",
            "time.apple.com",
            "push.apple.com",
            "stun.l.google.com",
        ]
    ) {
        self.enableFakeIP = enableFakeIP
        self.directDNSServer = directDNSServer
        self.remoteDNSServer = remoteDNSServer
        self.bootstrapDNS = bootstrapDNS
        self.fakeIPBypassDomains = fakeIPBypassDomains
    }
}

public struct AppSettings: Codable, Hashable, Sendable {
    public var tunnelMode: TunnelMode
    public var routingMode: RoutingMode
    public var defaultUnmatchedDirect: Bool
    public var globalHWIDMode: HWIDMode
    public var globalCustomHWID: String
    public var memoryLimitMB: Int       // Default 96 (profiles: 64 / 96 / 128)
    public var gogc: Int                // Default 50
    public var mixedProxyPort: Int      // Default 2080
    public var clashAPIPort: Int        // Default 19090
    public var tunInterfaceName: String // Default "utun99"
    public var dns: DNSConfig
    public var launchAtLogin: Bool
    public var language: AppLanguage?
    public var appearance: AppAppearance?
    public var globalUserAgentPreset: UserAgentPreset?
    public var globalCustomUserAgent: String?
    public var serverSortOrder: ServerSortOrder?
    public var pingTestURL: String?
    public var autoCheckUpdates: Bool?
    public var updateRepository: String?
    public var killSwitchEnabled: Bool?

    public static let defaultPingTestURL = "https://www.gstatic.com/generate_204"

    public init(
        tunnelMode: TunnelMode = .tun,
        routingMode: RoutingMode = .rule,
        defaultUnmatchedDirect: Bool = false,
        globalHWIDMode: HWIDMode = .stableHMAC,
        globalCustomHWID: String = "",
        memoryLimitMB: Int = 96,
        gogc: Int = 50,
        mixedProxyPort: Int = 2080,
        clashAPIPort: Int = 19090,
        tunInterfaceName: String = "utun99",
        dns: DNSConfig = DNSConfig(),
        launchAtLogin: Bool = false,
        language: AppLanguage? = nil,
        appearance: AppAppearance? = nil,
        globalUserAgentPreset: UserAgentPreset? = nil,
        globalCustomUserAgent: String? = nil,
        serverSortOrder: ServerSortOrder? = nil,
        pingTestURL: String? = nil,
        autoCheckUpdates: Bool? = nil,
        updateRepository: String? = nil,
        killSwitchEnabled: Bool? = nil
    ) {
        self.tunnelMode = tunnelMode
        self.routingMode = routingMode
        self.defaultUnmatchedDirect = defaultUnmatchedDirect
        self.globalHWIDMode = globalHWIDMode
        self.globalCustomHWID = globalCustomHWID
        self.memoryLimitMB = memoryLimitMB
        self.gogc = gogc
        self.mixedProxyPort = mixedProxyPort
        self.clashAPIPort = clashAPIPort
        self.tunInterfaceName = tunInterfaceName
        self.dns = dns
        self.launchAtLogin = launchAtLogin
        self.language = language
        self.appearance = appearance
        self.globalUserAgentPreset = globalUserAgentPreset
        self.globalCustomUserAgent = globalCustomUserAgent
        self.serverSortOrder = serverSortOrder
        self.pingTestURL = pingTestURL
        self.autoCheckUpdates = autoCheckUpdates
        self.updateRepository = updateRepository
        self.killSwitchEnabled = killSwitchEnabled
    }

    public var effectiveLanguage: AppLanguage {
        language ?? .auto
    }

    public var effectiveAppearance: AppAppearance {
        appearance ?? .system
    }

    public var effectiveUserAgentPreset: UserAgentPreset {
        globalUserAgentPreset ?? .happ
    }

    public var effectiveCustomUserAgent: String {
        globalCustomUserAgent ?? ""
    }

    public var effectiveServerSortOrder: ServerSortOrder {
        serverSortOrder ?? .original
    }

    public var effectivePingTestURL: String {
        let trimmed = pingTestURL?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lowercased = trimmed.lowercased()
        guard !trimmed.isEmpty,
              lowercased.hasPrefix("http://") || lowercased.hasPrefix("https://") else {
            return Self.defaultPingTestURL
        }
        return trimmed
    }

    public var effectiveAutoCheckUpdates: Bool {
        autoCheckUpdates ?? true
    }

    public var effectiveUpdateRepository: String {
        updateRepository?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public var effectiveKillSwitchEnabled: Bool {
        killSwitchEnabled ?? false
    }
}

/// Top-level persisted application configuration.
public struct NativeVPNConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var settings: AppSettings
    public var subscriptions: [Subscription]
    public var activeGlobalTarget: RouteTarget
    public var appRules: [AppRule]
    public var hostRules: [HostRule]
    public var ruleSets: [RuleSetDefinition]

    public init(
        schemaVersion: Int = 1,
        settings: AppSettings = AppSettings(),
        subscriptions: [Subscription] = [],
        activeGlobalTarget: RouteTarget = .direct,
        appRules: [AppRule] = [],
        hostRules: [HostRule] = [],
        ruleSets: [RuleSetDefinition] = NativeVPNConfig.defaultRuleSets()
    ) {
        self.schemaVersion = schemaVersion
        self.settings = settings
        self.subscriptions = subscriptions
        self.activeGlobalTarget = activeGlobalTarget
        self.appRules = appRules
        self.hostRules = hostRules
        self.ruleSets = ruleSets
    }

    public static func defaultRuleSets() -> [RuleSetDefinition] {
        [
            RuleSetDefinition(
                tag: "geosite-ru",
                displayName: "Российские домены (geosite-ru)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ru.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "geoip-ru",
                displayName: "Российские IP (geoip-ru)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ru.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "geosite-cn",
                displayName: "Китайские домены (geosite-cn)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "geoip-cn",
                displayName: "Китайские IP (geoip-cn)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "geosite-ir",
                displayName: "Иранские домены (geosite-ir)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ir.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "geoip-ir",
                displayName: "Иранские IP (geoip-ir)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ir.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "geosite-ads",
                displayName: "Реклама и трекеры (category-ads-all)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs",
                enabled: false,
                target: .block
            ),
            RuleSetDefinition(
                tag: "geosite-ai",
                displayName: "AI Services (OpenAI, Claude, Gemini)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ai-!cn.srs",
                enabled: false,
                target: .globalProxy
            ),
            RuleSetDefinition(
                tag: "geosite-apple",
                displayName: "Apple Services (iCloud, App Store, Apple ID)",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-apple.srs",
                enabled: false,
                target: .globalProxy
            ),
            RuleSetDefinition(
                tag: "geosite-telegram",
                displayName: "Telegram",
                remoteURL: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-telegram.srs",
                enabled: false,
                target: .globalProxy
            ),
            RuleSetDefinition(
                tag: "roscomvpn-direct",
                displayName: "RoscomVPN: Direct IPs (RU)",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geoip/release/sing-box/direct.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "roscomvpn-ru",
                displayName: "RoscomVPN: Russian domains",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/category-ru.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "roscomvpn-geoblock-ru",
                displayName: "RoscomVPN: Geoblocked in RU (VPN)",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/category-geoblock-ru.srs",
                enabled: false,
                target: .globalProxy
            ),
            RuleSetDefinition(
                tag: "roscomvpn-whitelist-ip",
                displayName: "RoscomVPN: Whitelist IPs (RU)",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geoip/release/sing-box/whitelist.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "roscomvpn-whitelist",
                displayName: "RoscomVPN: Whitelist domains (RU)",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/whitelist.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "roscomvpn-torrent",
                displayName: "RoscomVPN: Torrent (Direct)",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/torrent.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "roscomvpn-push",
                displayName: "RoscomVPN: Push notifications (Direct)",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/push.srs",
                enabled: false,
                target: .direct
            ),
            RuleSetDefinition(
                tag: "roscomvpn-ads",
                displayName: "RoscomVPN: Ads & trackers (Block)",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/category-ads.srs",
                enabled: false,
                target: .block
            ),
            RuleSetDefinition(
                tag: "roscomvpn-youtube",
                displayName: "RoscomVPN: YouTube",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/youtube.srs",
                enabled: false,
                target: .globalProxy
            ),
            RuleSetDefinition(
                tag: "roscomvpn-twitch",
                displayName: "RoscomVPN: Twitch",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/twitch.srs",
                enabled: false,
                target: .globalProxy
            ),
            RuleSetDefinition(
                tag: "roscomvpn-github",
                displayName: "RoscomVPN: GitHub",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/github.srs",
                enabled: false,
                target: .globalProxy
            ),
            RuleSetDefinition(
                tag: "roscomvpn-steam",
                displayName: "RoscomVPN: Steam",
                remoteURL: "https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/steam.srs",
                enabled: false,
                target: .globalProxy
            ),
        ]
    }
}
