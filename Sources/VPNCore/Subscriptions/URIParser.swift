import Foundation
import CoreFoundation

// MARK: - Shared Parsing Helpers

enum Base64Support {
    static func decode(_ value: String) -> Data? {
        let compact = value.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return nil }

        var normalized = compact
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        while normalized.hasSuffix("=") {
            normalized.removeLast()
        }
        guard !normalized.isEmpty, normalized.count % 4 != 1 else { return nil }

        let padding = (4 - normalized.count % 4) % 4
        if padding > 0 {
            normalized += String(repeating: "=", count: padding)
        }
        return Data(base64Encoded: normalized)
    }

    static func decodeUTF8(_ value: String) -> String? {
        guard let data = decode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func encodeURLSafeNoPadding(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

enum ParsingSupport {
    static func percentDecode(_ value: String) -> String {
        if let decoded = value.removingPercentEncoding {
            return decoded
        }

        // `removingPercentEncoding` returns nil for the whole string if even one
        // `%` sequence is malformed. Escape only malformed `%` characters and
        // retry so valid percent-encoded UTF-8 is still decoded correctly.
        let scalars = Array(value.unicodeScalars)
        var repaired = ""
        repaired.reserveCapacity(value.count)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "%" {
                if index + 2 < scalars.count,
                   isHexDigit(scalars[index + 1]),
                   isHexDigit(scalars[index + 2]) {
                    repaired.unicodeScalars.append(scalar)
                    repaired.unicodeScalars.append(scalars[index + 1])
                    repaired.unicodeScalars.append(scalars[index + 2])
                    index += 3
                } else {
                    repaired += "%25"
                    index += 1
                }
            } else {
                repaired.unicodeScalars.append(scalar)
                index += 1
            }
        }
        return repaired.removingPercentEncoding ?? value
    }

    static func decodeNestedIfNeeded(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let upperPrefix = trimmed.prefix(3).uppercased()
        if upperPrefix == "%7B" || upperPrefix == "%5B" {
            return percentDecode(trimmed)
        }
        return trimmed
    }

    static func parseBool(_ value: String?) -> Bool? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        switch raw.lowercased() {
        case "1", "true", "yes", "on", "enabled", "active":
            return true
        case "0", "false", "no", "off", "disabled", "inactive":
            return false
        default:
            return nil
        }
    }

    static func parseCSVList(_ values: [String]) -> [String]? {
        var result: [String] = []
        for value in values {
            for component in value.split(separator: ",") {
                let item = component.trimmingCharacters(in: .whitespacesAndNewlines)
                if !item.isEmpty {
                    result.append(item)
                }
            }
        }
        return result.isEmpty ? nil : result
    }

    static func parseAddressList(_ values: [String]) -> [String] {
        var result: [String] = []
        for value in values {
            let parts = value.split(whereSeparator: {
                $0 == "," || $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r"
            })
            for part in parts {
                let item = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !item.isEmpty {
                    result.append(item)
                }
            }
        }
        return result
    }

    static func parseBandwidthMbps(_ raw: String?) -> Int? {
        guard let raw,
              let trimmed = nonEmpty(raw) else {
            return nil
        }

        let lower = trimmed.lowercased()
        let numericPrefix = lower
            .drop(while: { $0.isWhitespace })
            .prefix(while: { $0.isNumber || $0 == "." || $0 == "," })
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(numericPrefix), value.isFinite else { return nil }

        if lower.contains("gbps") || lower.contains("gbit") || lower.contains("gb/s") {
            return Int((value * 1000).rounded())
        }
        if lower.contains("kbps") || lower.contains("kbit") || lower.contains("kb/s") {
            return Int((value / 1000).rounded())
        }
        return Int(value.rounded())
    }

    static func normalizeTransportType(_ raw: String?) -> String {
        guard let raw = nonEmpty(raw ?? "") else { return "tcp" }
        switch raw.lowercased() {
        case "ws", "websocket":
            return "ws"
        case "grpc", "gun":
            return "grpc"
        case "http", "h2", "http2":
            return "http"
        case "httpupgrade", "http-upgrade", "http_upgrade":
            return "httpupgrade"
        case "xhttp", "splithttp", "split-http", "split_http":
            return "xhttp"
        case "tcp", "raw", "none", "":
            return "tcp"
        default:
            return raw.lowercased()
        }
    }

    static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    static func byteList(from value: Any?) -> [Int]? {
        if let array = value as? [Any] {
            var result: [Int] = []
            for item in array {
                guard let number = ParsingValue.int(item), (0...255).contains(number) else {
                    return nil
                }
                result.append(number)
            }
            return result.isEmpty ? nil : result
        }

        guard let raw = ParsingValue.string(value), let trimmed = nonEmpty(raw) else {
            return nil
        }

        var unwrapped = trimmed
        if unwrapped.hasPrefix("["), unwrapped.hasSuffix("]") {
            unwrapped.removeFirst()
            unwrapped.removeLast()
        }

        let parts = unwrapped.split(whereSeparator: {
            $0 == "," || $0 == ";" || $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r"
        })
        if !parts.isEmpty {
            var numbers: [Int] = []
            var allValid = true
            for part in parts {
                let token = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
                let parsed: Int?
                if token.lowercased().hasPrefix("0x") {
                    parsed = Int(token.dropFirst(2), radix: 16)
                } else {
                    parsed = Int(token)
                }
                guard let parsed, (0...255).contains(parsed) else {
                    allValid = false
                    break
                }
                numbers.append(parsed)
            }
            if allValid, !numbers.isEmpty {
                return numbers
            }
        }

        if let data = Base64Support.decode(trimmed), !data.isEmpty {
            return data.map { Int($0) }
        }
        return nil
    }

    static func protocolLabel(_ proto: ProxyProtocol) -> String {
        switch proto {
        case .vless: return "VLESS"
        case .vmess: return "VMess"
        case .trojan: return "Trojan"
        case .shadowsocks: return "Shadowsocks"
        case .shadowtls: return "ShadowTLS"
        case .hysteria2: return "Hysteria2"
        case .hysteria: return "Hysteria"
        case .tuic: return "TUIC"
        case .anytls: return "AnyTLS"
        case .masque: return "MASQUE"
        case .wireguard: return "WireGuard"
        case .amneziawg: return "AmneziaWG"
        case .ssh: return "SSH"
        case .socks: return "SOCKS"
        case .http: return "HTTP"
        case .rawSingBox: return "Sing-box"
        }
    }

    static func fallbackNodeName(
        prefix: String?,
        index: Int,
        proto: ProxyProtocol,
        server: String,
        port: Int
    ) -> String {
        if let prefix = nonEmpty(prefix) {
            return "\(prefix) \(index + 1)"
        }
        let label = protocolLabel(proto)
        if let host = nonEmpty(server) {
            return "\(label) \(host):\(port)"
        }
        return "\(label) \(index + 1)"
    }

    private static func isHexDigit(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 48...57, 65...70, 97...102:
            return true
        default:
            return false
        }
    }
}

enum ParsingValue {
    static func normalizedKey(_ key: String) -> String {
        String(key.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func rawDictionary(_ value: Any?) -> [String: Any]? {
        guard let value else { return nil }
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

    static func dictionary(_ value: Any?) -> [String: Any]? {
        guard let raw = rawDictionary(value) else { return nil }
        var normalized: [String: Any] = [:]
        for (key, item) in raw {
            normalized[normalizedKey(key)] = item
        }
        return normalized
    }

    static func string(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let string = value as? String {
            return string
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            return number.stringValue
        }
        if let boolean = value as? Bool {
            return boolean ? "true" : "false"
        }
        return nil
    }

    static func isBooleanValue(_ value: Any?) -> Bool {
        guard let value, let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    static func int(_ value: Any?) -> Int? {
        guard let value else { return nil }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let integer = value as? Int {
            return integer
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return Int(trimmed)
        }
        return nil
    }

    static func bool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let boolean = value as? Bool {
            return boolean
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        if let string = value as? String {
            return ParsingSupport.parseBool(string)
        }
        return nil
    }

    static func stringArray(_ value: Any?) -> [String]? {
        guard let value else { return nil }
        if let array = value as? [Any] {
            let strings = array.compactMap { string($0) }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return strings.isEmpty ? nil : strings
        }
        if let string = string(value) {
            let values = string.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return values.isEmpty ? nil : values
        }
        return nil
    }

    static func jsonString(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let string = value as? String {
            return ParsingSupport.nonEmpty(string)
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
           let encoded = String(data: data, encoding: .utf8) {
            return encoded
        }
        return ParsingSupport.nonEmpty(string(value))
    }

    static func semicolonEncodedOptions(_ value: Any?) -> String? {
        if let string = value as? String {
            return ParsingSupport.nonEmpty(string)
        }
        guard let dictionary = rawDictionary(value) else { return nil }

        var entries: [String] = []
        for key in dictionary.keys.sorted() {
            guard let item = dictionary[key] else { continue }
            if isBooleanValue(item) {
                if bool(item) == true {
                    entries.append(key)
                }
            } else if let array = item as? [Any] {
                let values = array.compactMap { string($0) }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !values.isEmpty {
                    entries.append("\(key)=\(values.joined(separator: ","))")
                }
            } else if let stringValue = string(item),
                      let trimmed = ParsingSupport.nonEmpty(stringValue) {
                entries.append("\(key)=\(trimmed)")
            }
        }
        return entries.isEmpty ? nil : entries.joined(separator: ";")
    }
}

struct HostPort: Equatable, Sendable {
    let host: String
    let port: Int
}

enum HostPortParser {
    static func parse(_ raw: String, defaultPort: Int? = nil) -> HostPort? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("[") {
            guard let closing = trimmed.firstIndex(of: "]") else { return nil }
            let hostStart = trimmed.index(after: trimmed.startIndex)
            let rawHost = String(trimmed[hostStart..<closing])
            let host = ParsingSupport.percentDecode(rawHost)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = trimmed[trimmed.index(after: closing)...]
            if suffix.isEmpty {
                guard let port = defaultPort else { return nil }
                return HostPort(host: host, port: port)
            }
            guard suffix.first == ":" else { return nil }
            let portString = String(suffix.dropFirst())
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if portString.isEmpty {
                guard let port = defaultPort else { return nil }
                return HostPort(host: host, port: port)
            }
            guard let port = Int(portString) else { return nil }
            return HostPort(host: host, port: port)
        }

        let colonCount = trimmed.filter { $0 == ":" }.count
        if colonCount >= 2 {
            // Unbracketed IPv6 has no unambiguous port delimiter. Treat the
            // whole component as a host and apply the protocol default port.
            let host = ParsingSupport.percentDecode(trimmed)
            return HostPort(host: host, port: defaultPort ?? 0)
        }

        if colonCount == 1, let colonIndex = trimmed.lastIndex(of: ":") {
            let rawHost = String(trimmed[..<colonIndex])
            let host = ParsingSupport.percentDecode(rawHost)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let portString = String(trimmed[trimmed.index(after: colonIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if portString.isEmpty {
                guard let port = defaultPort else { return nil }
                return HostPort(host: host, port: port)
            }
            guard let port = Int(portString) else { return nil }
            return HostPort(host: host, port: port)
        }

        guard let port = defaultPort else { return nil }
        let host = ParsingSupport.percentDecode(trimmed)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return HostPort(host: host, port: port)
    }
}

struct RawURIComponents: Sendable {
    let original: String
    let scheme: String
    let head: String
    let rawUserinfo: String?
    let rawHostPort: String
    let path: String?
    let query: [String: [String]]
    let fragment: String?

    func values(_ key: String) -> [String] {
        (query[ParsingValue.normalizedKey(key)] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func value(_ keys: String...) -> String? {
        for key in keys {
            let normalized = ParsingValue.normalizedKey(key)
            if let candidates = query[normalized] {
                for candidate in candidates {
                    let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return trimmed
                    }
                }
            }
        }
        return nil
    }

    func has(_ key: String) -> Bool {
        query[ParsingValue.normalizedKey(key)] != nil
    }

    static func parse(_ input: String) -> RawURIComponents? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let schemeSeparator = trimmed.range(of: "://") else {
            return nil
        }
        let scheme = String(trimmed[..<schemeSeparator.lowerBound]).lowercased()
        guard !scheme.isEmpty else { return nil }

        var body = String(trimmed[schemeSeparator.upperBound...])

        var fragment: String? = nil
        if let hashIndex = body.firstIndex(of: "#") {
            let rawFragment = String(body[body.index(after: hashIndex)...])
            let decoded = ParsingSupport.percentDecode(rawFragment)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            fragment = decoded.isEmpty ? nil : decoded
            body = String(body[..<hashIndex])
        }

        var rawQuery: String? = nil
        if let queryIndex = body.firstIndex(of: "?") {
            rawQuery = String(body[body.index(after: queryIndex)...])
            body = String(body[..<queryIndex])
        }

        let head = body
        var rawUserinfo: String? = nil
        var hostAndPath = head
        if let atIndex = head.lastIndex(of: "@") {
            let userinfo = String(head[..<atIndex])
            rawUserinfo = userinfo.isEmpty ? nil : userinfo
            hostAndPath = String(head[head.index(after: atIndex)...])
        }

        let (rawHostPort, path) = splitHostAndPath(hostAndPath)

        var query: [String: [String]] = [:]
        if let rawQuery {
            for pair in rawQuery.split(separator: "&", omittingEmptySubsequences: true) {
                let pairString = String(pair)
                let rawKey: String
                let rawValue: String
                if let equalsIndex = pairString.firstIndex(of: "=") {
                    rawKey = String(pairString[..<equalsIndex])
                    rawValue = String(pairString[pairString.index(after: equalsIndex)...])
                } else {
                    rawKey = pairString
                    rawValue = ""
                }
                let key = ParsingValue.normalizedKey(ParsingSupport.percentDecode(rawKey))
                guard !key.isEmpty else { continue }
                let value = ParsingSupport.percentDecode(rawValue)
                query[key, default: []].append(value)
            }
        }

        return RawURIComponents(
            original: trimmed,
            scheme: scheme,
            head: head,
            rawUserinfo: rawUserinfo,
            rawHostPort: rawHostPort,
            path: path,
            query: query,
            fragment: fragment
        )
    }

    private static func splitHostAndPath(_ value: String) -> (String, String?) {
        if value.hasPrefix("[") {
            guard let close = value.firstIndex(of: "]") else {
                return (value, nil)
            }
            let afterClose = value.index(after: close)
            if let slash = value[afterClose...].firstIndex(of: "/") {
                return (String(value[..<slash]), String(value[slash...]))
            }
            return (value, nil)
        }
        if let slash = value.firstIndex(of: "/") {
            return (String(value[..<slash]), String(value[slash...]))
        }
        return (value, nil)
    }
}

// MARK: - URI Parser

public enum URIParser {
    public static let supportedSchemes: Set<String> = [
        "vless",
        "vmess",
        "trojan",
        "ss",
        "hy2",
        "hysteria2",
        "hysteria",
        "tuic",
        "anytls",
        "wg",
        "awg",
        "socks",
        "socks5",
        "http",
        "https",
        "ssh",
    ]

    public static func parse(_ uri: String, defaultName: String? = nil) -> ServerNode? {
        guard let raw = RawURIComponents.parse(uri),
              supportedSchemes.contains(raw.scheme) else {
            return nil
        }

        switch raw.scheme {
        case "vless":
            return parseVLESS(raw, defaultName: defaultName)
        case "vmess":
            return parseVMess(raw, defaultName: defaultName)
        case "trojan":
            return parseTrojan(raw, defaultName: defaultName)
        case "ss":
            return parseShadowsocks(raw, defaultName: defaultName)
        case "hy2", "hysteria2":
            return parseHysteria2(raw, defaultName: defaultName)
        case "hysteria":
            return parseHysteria(raw, defaultName: defaultName)
        case "tuic":
            return parseTUIC(raw, defaultName: defaultName)
        case "anytls":
            return parseAnyTLS(raw, defaultName: defaultName)
        case "wg", "awg":
            return parseWireGuard(raw, defaultName: defaultName)
        case "socks", "socks5":
            return parseSOCKS(raw, defaultName: defaultName)
        case "http", "https":
            return parseHTTP(raw, defaultName: defaultName)
        case "ssh":
            return parseSSH(raw, defaultName: defaultName)
        default:
            return nil
        }
    }

    public static func parse(uri: String, defaultName: String? = nil) -> ServerNode? {
        parse(uri, defaultName: defaultName)
    }

    public static func parseAll(_ text: String, defaultNamePrefix: String? = nil) -> [ServerNode] {
        var result: [ServerNode] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix(";") else {
                continue
            }
            let fallback = ParsingSupport.nonEmpty(defaultNamePrefix).map {
                "\($0) \(result.count + 1)"
            }
            if let node = parse(trimmed, defaultName: fallback) {
                result.append(node)
            }
        }
        return result
    }

    // MARK: VLESS

    private static func parseVLESS(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 443) else {
            return nil
        }
        let uuid = ParsingSupport.nonEmpty(raw.rawUserinfo.map(ParsingSupport.percentDecode))
        let security = raw.value("security")?.lowercased()
        let tls = parseTLS(from: raw, security: security, defaultEnabled: false)
        let transport = parseTransport(from: raw)
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .vless,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .vless,
            server: endpoint.host,
            port: endpoint.port,
            uuid: uuid,
            flow: raw.value("flow"),
            packetEncoding: raw.value("packetEncoding", "packet_encoding"),
            tls: tls,
            transport: transport,
            sourceURI: raw.original
        )
    }

    // MARK: VMess

    private static func parseVMess(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        if raw.rawUserinfo == nil,
           !raw.head.contains("?") {
            let encoded = ParsingSupport.percentDecode(raw.head)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = Base64Support.decode(encoded),
               let object = try? JSONSerialization.jsonObject(with: data, options: []),
               let dictionary = ParsingValue.dictionary(object) {
                return parseVMessJSON(
                    dictionary,
                    original: raw.original,
                    fragmentName: raw.fragment,
                    defaultName: defaultName
                )
            }
        }

        return parseVMessURL(raw, defaultName: defaultName)
    }

    private static func parseVMessJSON(
        _ dictionary: [String: Any],
        original: String,
        fragmentName: String?,
        defaultName: String?
    ) -> ServerNode? {
        guard let server = ParsingValue.string(dictionary["add"]) ?? ParsingValue.string(dictionary["server"]),
              let port = ParsingValue.int(dictionary["port"]) else {
            return nil
        }

        let uuid = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["id"]) ?? ParsingValue.string(dictionary["uuid"])
        )
        let alterId = ParsingValue.int(dictionary["aid"]) ?? ParsingValue.int(dictionary["alterid"])
        let cipher = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["scy"])
                ?? ParsingValue.string(dictionary["cipher"])
                ?? ParsingValue.string(dictionary["encryption"])
        )

        let securityField = ParsingValue.string(dictionary["security"])?.lowercased()
        var method = cipher
        if method == nil, let securityField,
           !["tls", "reality", "none", "true", "false"].contains(securityField) {
            method = securityField
        }

        let packetEncoding = ParsingValue.string(dictionary["packetencoding"])
            ?? ParsingValue.string(dictionary["packetEncoding"])

        let transport = parseVMessJSONTransport(dictionary)
        let tls = parseVMessJSONTLS(dictionary, server: server)
        let fragment = ParsingSupport.nonEmpty(fragmentName)
        let ps = ParsingSupport.nonEmpty(ParsingValue.string(dictionary["ps"])
            ?? ParsingValue.string(dictionary["name"]))
        let name = ps ?? fragment ?? ParsingSupport.nonEmpty(defaultName)
            ?? ParsingSupport.fallbackNodeName(
                prefix: nil,
                index: 0,
                proto: .vmess,
                server: server,
                port: port
            )

        return ServerNode(
            name: name,
            proto: .vmess,
            server: server,
            port: port,
            uuid: uuid,
            method: method,
            alterId: alterId,
            packetEncoding: packetEncoding,
            tls: tls,
            transport: transport,
            sourceURI: original
        )
    }

    private static func parseVMessURL(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 443) else {
            return nil
        }
        let uuid = ParsingSupport.nonEmpty(raw.rawUserinfo.map(ParsingSupport.percentDecode))
        let securityRaw = raw.value("security")?.lowercased()
        let tlsFlag = raw.value("tls")?.lowercased()
        let cipher = ParsingSupport.nonEmpty(
            raw.value("encryption", "scy", "method")
                ?? (securityRaw != nil && !["tls", "reality", "none", "true", "false"].contains(securityRaw!) ? securityRaw : nil)
        )
        let tlsEnabled = securityRaw == "tls" || securityRaw == "reality"
            || tlsFlag == "tls" || tlsFlag == "reality" || tlsFlag == "true" || tlsFlag == "1"
            || ParsingSupport.parseBool(raw.value("tls")) == true
            || raw.value("pbk") != nil

        let tls: TLSConfig? = tlsEnabled
            ? buildTLSConfig(from: raw)
            : nil
        let transport = parseTransport(from: raw)
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .vmess,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .vmess,
            server: endpoint.host,
            port: endpoint.port,
            uuid: uuid,
            method: cipher,
            alterId: ParsingValue.int(raw.value("alterId", "aid")),
            packetEncoding: raw.value("packetEncoding", "packet_encoding"),
            tls: tls,
            transport: transport,
            sourceURI: raw.original
        )
    }

    private static func parseVMessJSONTLS(
        _ dictionary: [String: Any],
        server: String
    ) -> TLSConfig? {
        let tlsValue = dictionary["tls"]
        let tlsDictionary = ParsingValue.dictionary(tlsValue)
        let security = ParsingValue.string(dictionary["security"])?.lowercased()
        let tlsString = ParsingValue.string(tlsValue)?.lowercased()
        let boolFlag = ParsingValue.bool(tlsValue)
        let reality = ParsingValue.dictionary(dictionary["reality"])
            ?? ParsingValue.dictionary(tlsDictionary?["reality"])
        let publicKey = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["pbk"])
                ?? ParsingValue.string(reality?["publickey"])
        )
        let enabled = boolFlag == true
            || tlsString == "tls"
            || tlsString == "reality"
            || security == "tls"
            || security == "reality"
            || tlsDictionary != nil
            || publicKey != nil

        guard enabled else { return nil }

        let serverName = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["sni"])
                ?? ParsingValue.string(dictionary["servername"])
                ?? ParsingValue.string(tlsDictionary?["servername"])
                ?? ParsingValue.string(tlsDictionary?["sni"])
        )
        let insecure = ParsingValue.bool(dictionary["allowinsecure"])
            ?? ParsingValue.bool(dictionary["skipcertverify"])
            ?? ParsingValue.bool(dictionary["insecure"])
            ?? ParsingValue.bool(tlsDictionary?["insecure"])
            ?? false
        let alpn = ParsingValue.stringArray(dictionary["alpn"])
            ?? ParsingValue.stringArray(tlsDictionary?["alpn"])
        let fingerprint = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["fp"])
                ?? ParsingValue.string(dictionary["fingerprint"])
                ?? ParsingValue.string(tlsDictionary?["fingerprint"])
        )
        let shortID = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["sid"])
                ?? ParsingValue.string(dictionary["shortid"])
                ?? ParsingValue.string(reality?["shortid"])
        )
        let mlkem = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["pqv"])
                ?? ParsingValue.string(dictionary["mlkem768"])
                ?? ParsingValue.string(reality?["pqv"])
                ?? ParsingValue.string(reality?["mlkem768"])
        )

        return TLSConfig(
            enabled: true,
            serverName: serverName,
            insecure: insecure,
            alpn: alpn,
            fingerprint: fingerprint,
            realityPublicKey: publicKey,
            realityShortID: shortID,
            realityMLKEM768: mlkem
        )
    }

    private static func parseVMessJSONTransport(_ dictionary: [String: Any]) -> TransportConfig? {
        let networkRaw = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["net"])
                ?? ParsingValue.string(dictionary["network"])
        )
        let path = ParsingSupport.nonEmpty(ParsingValue.string(dictionary["path"]))
        let host = ParsingSupport.nonEmpty(ParsingValue.string(dictionary["host"]))
        let headerType = ParsingValue.string(dictionary["type"])?.lowercased()
        let explicitServiceName = ParsingSupport.nonEmpty(
            ParsingValue.string(dictionary["servicename"])
                ?? ParsingValue.string(dictionary["serviceName"])
        )
        let mode = ParsingSupport.nonEmpty(ParsingValue.string(dictionary["mode"]))
        let extra = ParsingValue.jsonString(dictionary["extra"])

        guard networkRaw != nil || path != nil || host != nil || explicitServiceName != nil || mode != nil || extra != nil else {
            return nil
        }

        var type = ParsingSupport.normalizeTransportType(networkRaw ?? "tcp")
        if type == "tcp", headerType == "http" {
            type = "http"
        }

        let serviceName: String?
        if type == "grpc" {
            serviceName = explicitServiceName ?? path
        } else {
            serviceName = explicitServiceName
        }

        return TransportConfig(
            type: type,
            path: path,
            host: host,
            serviceName: serviceName,
            headers: nil,
            xhttpMode: type == "xhttp" ? mode : nil,
            xhttpExtraJSON: type == "xhttp" ? extra : nil
        )
    }

    // MARK: Trojan

    private static func parseTrojan(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 443) else {
            return nil
        }
        let password = ParsingSupport.nonEmpty(raw.rawUserinfo.map(ParsingSupport.percentDecode))
            ?? ParsingSupport.nonEmpty(raw.value("password"))
        let security = raw.value("security")?.lowercased()
        let tls = security == "none" ? nil : buildTLSConfig(from: raw)
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .trojan,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .trojan,
            server: endpoint.host,
            port: endpoint.port,
            password: password,
            flow: raw.value("flow"),
            tls: tls,
            transport: parseTransport(from: raw),
            sourceURI: raw.original
        )
    }

    // MARK: Shadowsocks

    private static func parseShadowsocks(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        var credentialsRaw: String
        var hostPortRaw: String

        if let userinfo = raw.rawUserinfo {
            credentialsRaw = userinfo
            hostPortRaw = raw.rawHostPort
        } else {
            var token = raw.head.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.hasSuffix("/") {
                token.removeLast()
            }
            guard let decoded = Base64Support.decodeUTF8(ParsingSupport.percentDecode(token)),
                  let atIndex = decoded.lastIndex(of: "@") else {
                return nil
            }
            credentialsRaw = String(decoded[..<atIndex])
            hostPortRaw = String(decoded[decoded.index(after: atIndex)...])
            if hostPortRaw.hasSuffix("/") {
                hostPortRaw.removeLast()
            }
        }

        guard let (method, password) = parseShadowsocksCredentials(credentialsRaw),
              let endpoint = HostPortParser.parse(
                ParsingSupport.percentDecode(hostPortRaw),
                defaultPort: 8388
              ) else {
            return nil
        }

        var plugin: String? = nil
        var pluginOpts: String? = nil
        if let pluginValue = ParsingSupport.nonEmpty(raw.value("plugin")) {
            let components = pluginValue
                .split(separator: ";", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            plugin = ParsingSupport.nonEmpty(components.first ?? "")
            if components.count > 1 {
                let options = components.dropFirst().filter { !$0.isEmpty }.joined(separator: ";")
                pluginOpts = ParsingSupport.nonEmpty(options)
            }
        }

        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .shadowsocks,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .shadowsocks,
            server: endpoint.host,
            port: endpoint.port,
            password: password,
            method: method,
            plugin: plugin,
            pluginOpts: pluginOpts,
            sourceURI: raw.original
        )
    }

    private static func parseShadowsocksCredentials(_ raw: String) -> (method: String, password: String)? {
        let decoded = ParsingSupport.percentDecode(raw)
        if let colon = decoded.firstIndex(of: ":") {
            let method = String(decoded[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            let password = String(decoded[decoded.index(after: colon)...])
            guard !method.isEmpty, !password.isEmpty else { return nil }
            return (method, password)
        }

        if let utf8 = Base64Support.decodeUTF8(decoded),
           let colon = utf8.firstIndex(of: ":") {
            let method = String(utf8[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            let password = String(utf8[utf8.index(after: colon)...])
            guard !method.isEmpty, !password.isEmpty else { return nil }
            return (method, password)
        }
        return nil
    }

    // MARK: Hysteria2

    private static func parseHysteria2(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 443) else {
            return nil
        }
        let password = ParsingSupport.nonEmpty(raw.rawUserinfo.map(ParsingSupport.percentDecode))
            ?? ParsingSupport.nonEmpty(raw.value("password", "auth"))
        let tls = TLSConfig(
            enabled: true,
            serverName: raw.value("sni", "peer"),
            insecure: ParsingSupport.parseBool(
                raw.value("insecure", "allowInsecure", "allow_insecure")
            ) ?? false,
            alpn: ParsingSupport.parseCSVList(raw.values("alpn")),
            fingerprint: raw.value("fp", "fingerprint"),
            realityPublicKey: nil,
            realityShortID: nil,
            realityMLKEM768: nil
        )
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .hysteria2,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .hysteria2,
            server: endpoint.host,
            port: endpoint.port,
            password: password,
            obfsType: raw.value("obfs"),
            obfsPassword: raw.value("obfs-password", "obfs_password", "obfsPassword"),
            upMbps: ParsingSupport.parseBandwidthMbps(raw.value("upmbps", "up_mbps", "up")),
            downMbps: ParsingSupport.parseBandwidthMbps(raw.value("downmbps", "down_mbps", "down")),
            tls: tls,
            sourceURI: raw.original
        )
    }

    // MARK: Hysteria (v1)

    private static func parseHysteria(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 443) else {
            return nil
        }
        let auth = ParsingSupport.nonEmpty(raw.value("auth", "auth_str", "authStr"))
            ?? ParsingSupport.nonEmpty(raw.rawUserinfo.map(ParsingSupport.percentDecode))
        let tls = TLSConfig(
            enabled: true,
            serverName: raw.value("peer", "sni"),
            insecure: ParsingSupport.parseBool(
                raw.value("insecure", "allowInsecure", "allow_insecure")
            ) ?? false,
            alpn: ParsingSupport.parseCSVList(raw.values("alpn")),
            fingerprint: raw.value("fp", "fingerprint"),
            realityPublicKey: nil,
            realityShortID: nil,
            realityMLKEM768: nil
        )
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .hysteria,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .hysteria,
            server: endpoint.host,
            port: endpoint.port,
            password: auth,
            obfsType: raw.value("obfs"),
            obfsPassword: raw.value("obfsParam", "obfs-param", "obfs_password"),
            upMbps: ParsingSupport.parseBandwidthMbps(raw.value("upmbps", "up_mbps", "up")),
            downMbps: ParsingSupport.parseBandwidthMbps(raw.value("downmbps", "down_mbps", "down")),
            tls: tls,
            sourceURI: raw.original
        )
    }

    // MARK: TUIC

    private static func parseTUIC(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 443) else {
            return nil
        }

        var uuid: String? = nil
        var password: String? = nil
        if let rawUserinfo = raw.rawUserinfo {
            let pair = rawUserinfo.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if let first = pair.first {
                uuid = ParsingSupport.nonEmpty(ParsingSupport.percentDecode(String(first)))
            }
            if pair.count > 1 {
                password = ParsingSupport.nonEmpty(ParsingSupport.percentDecode(String(pair[1])))
            }
        }
        uuid = uuid ?? ParsingSupport.nonEmpty(raw.value("uuid"))
        password = password ?? ParsingSupport.nonEmpty(raw.value("password"))

        let tls = TLSConfig(
            enabled: true,
            serverName: raw.value("sni", "peer"),
            insecure: ParsingSupport.parseBool(
                raw.value("allowInsecure", "allow_insecure", "insecure")
            ) ?? false,
            alpn: ParsingSupport.parseCSVList(raw.values("alpn")),
            fingerprint: raw.value("fp", "fingerprint"),
            realityPublicKey: nil,
            realityShortID: nil,
            realityMLKEM768: nil
        )
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .tuic,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .tuic,
            server: endpoint.host,
            port: endpoint.port,
            uuid: uuid,
            password: password,
            congestionControl: raw.value("congestion_control", "congestionControl", "congestion-control"),
            udpRelayMode: raw.value("udp_relay_mode", "udpRelayMode", "udp-relay-mode"),
            tls: tls,
            sourceURI: raw.original
        )
    }

    // MARK: AnyTLS

    private static func parseAnyTLS(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 443) else {
            return nil
        }
        let password = ParsingSupport.nonEmpty(raw.rawUserinfo.map(ParsingSupport.percentDecode))
            ?? ParsingSupport.nonEmpty(raw.value("password"))
        let tls = TLSConfig(
            enabled: true,
            serverName: raw.value("sni", "peer"),
            insecure: ParsingSupport.parseBool(
                raw.value("insecure", "allowInsecure", "allow_insecure")
            ) ?? false,
            alpn: ParsingSupport.parseCSVList(raw.values("alpn")),
            fingerprint: raw.value("fp", "fingerprint"),
            realityPublicKey: nil,
            realityShortID: nil,
            realityMLKEM768: nil
        )
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .anytls,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .anytls,
            server: endpoint.host,
            port: endpoint.port,
            password: password,
            tls: tls,
            sourceURI: raw.original
        )
    }

    // MARK: WireGuard / AmneziaWG

    private static func parseWireGuard(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        let userinfoKey = ParsingSupport.nonEmpty(
            raw.rawUserinfo.map(ParsingSupport.percentDecode)
        )
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 51820),
              let privateKey = ParsingSupport.nonEmpty(
                userinfoKey ?? raw.value("privateKey", "private_key")
              ),
              let publicKey = ParsingSupport.nonEmpty(
                raw.value("publicKey", "public_key", "peerPublicKey", "peer_public_key")
              ) else {
            return nil
        }

        let addresses = ParsingSupport.parseAddressList(
            raw.values("address")
                + raw.values("addresses")
                + raw.values("localAddress")
                + raw.values("ip")
        )
        let reservedRaw = raw.values("reserved").joined(separator: ",")
        let config = WireGuardConfig(
            privateKey: privateKey,
            peerPublicKey: publicKey,
            preSharedKey: raw.value("presharedKey", "preshared_key", "presharedkey", "psk"),
            localAddresses: addresses,
            mtu: ParsingValue.int(raw.value("mtu")),
            reserved: ParsingSupport.byteList(from: reservedRaw),
            jc: ParsingValue.int(raw.value("jc")),
            jmin: ParsingValue.int(raw.value("jmin")),
            jmax: ParsingValue.int(raw.value("jmax")),
            s1: ParsingValue.int(raw.value("s1")),
            s2: ParsingValue.int(raw.value("s2")),
            s3: ParsingValue.int(raw.value("s3")),
            s4: ParsingValue.int(raw.value("s4")),
            h1: raw.value("h1"),
            h2: raw.value("h2"),
            h3: raw.value("h3"),
            h4: raw.value("h4"),
            i1: raw.value("i1"),
            i2: raw.value("i2"),
            i3: raw.value("i3"),
            i4: raw.value("i4"),
            i5: raw.value("i5")
        )
        let proto: ProxyProtocol = raw.scheme == "awg" || config.isAmneziaWG
            ? .amneziawg
            : .wireguard
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: proto,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: proto,
            server: endpoint.host,
            port: endpoint.port,
            wireGuard: config,
            sourceURI: raw.original
        )
    }

    // MARK: SOCKS / HTTP / SSH

    private static func parseSOCKS(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 1080) else {
            return nil
        }
        let credentials = parseUserPassword(raw.rawUserinfo, allowBase64: true)
        let tlsRaw = raw.value("tls", "security")?.lowercased()
        let tlsEnabled = tlsRaw == "tls"
            || tlsRaw == "reality"
            || ParsingSupport.parseBool(tlsRaw) == true
        let tls = tlsEnabled
            ? TLSConfig(
                enabled: true,
                serverName: raw.value("sni") ?? ParsingSupport.nonEmpty(endpoint.host),
                insecure: ParsingSupport.parseBool(raw.value("allowInsecure", "insecure")) ?? false,
                alpn: ParsingSupport.parseCSVList(raw.values("alpn")),
                fingerprint: raw.value("fp", "fingerprint"),
                realityPublicKey: nil,
                realityShortID: nil,
                realityMLKEM768: nil
            )
            : nil
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .socks,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .socks,
            server: endpoint.host,
            port: endpoint.port,
            password: credentials?.password,
            username: credentials?.username,
            tls: tls,
            sourceURI: raw.original
        )
    }

    private static func parseHTTP(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        let isHTTPS = raw.scheme == "https"
        guard let endpoint = HostPortParser.parse(
            raw.rawHostPort,
            defaultPort: isHTTPS ? 443 : 80
        ) else {
            return nil
        }
        let credentials = parseUserPassword(raw.rawUserinfo, allowBase64: true)
        let tlsRaw = raw.value("tls", "security")?.lowercased()
        let tlsEnabled = isHTTPS
            || tlsRaw == "tls"
            || tlsRaw == "reality"
            || ParsingSupport.parseBool(tlsRaw) == true
        let tls = tlsEnabled
            ? TLSConfig(
                enabled: true,
                serverName: raw.value("sni") ?? ParsingSupport.nonEmpty(endpoint.host),
                insecure: ParsingSupport.parseBool(
                    raw.value("allowInsecure", "insecure", "skip-cert-verify")
                ) ?? false,
                alpn: ParsingSupport.parseCSVList(raw.values("alpn")),
                fingerprint: raw.value("fp", "fingerprint"),
                realityPublicKey: nil,
                realityShortID: nil,
                realityMLKEM768: nil
            )
            : nil
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .http,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .http,
            server: endpoint.host,
            port: endpoint.port,
            password: credentials?.password,
            username: credentials?.username,
            tls: tls,
            sourceURI: raw.original
        )
    }

    private static func parseSSH(_ raw: RawURIComponents, defaultName: String?) -> ServerNode? {
        guard let endpoint = HostPortParser.parse(raw.rawHostPort, defaultPort: 22) else {
            return nil
        }
        let credentials = parseUserPassword(raw.rawUserinfo, allowBase64: false)
        let privateKey = ParsingSupport.nonEmpty(
            raw.value("privateKey", "private_key", "identityFile")
        )
        let name = nodeName(
            raw: raw,
            defaultName: defaultName,
            proto: .ssh,
            server: endpoint.host,
            port: endpoint.port
        )

        return ServerNode(
            name: name,
            proto: .ssh,
            server: endpoint.host,
            port: endpoint.port,
            password: credentials?.password ?? raw.value("password"),
            username: credentials?.username ?? raw.value("username"),
            privateKey: privateKey,
            sourceURI: raw.original
        )
    }

    private static func parseUserPassword(
        _ rawUserinfo: String?,
        allowBase64: Bool
    ) -> (username: String?, password: String?)? {
        guard let rawUserinfo else { return nil }
        let decoded = ParsingSupport.percentDecode(rawUserinfo)
        if let colon = decoded.firstIndex(of: ":") {
            let username = String(decoded[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            let password = String(decoded[decoded.index(after: colon)...])
            return (
                username.isEmpty ? nil : username,
                password.isEmpty ? nil : password
            )
        }

        if allowBase64,
           let base64Decoded = Base64Support.decodeUTF8(decoded),
           let colon = base64Decoded.firstIndex(of: ":") {
            let username = String(base64Decoded[..<colon])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let password = String(base64Decoded[base64Decoded.index(after: colon)...])
            return (
                username.isEmpty ? nil : username,
                password.isEmpty ? nil : password
            )
        }

        let username = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return (username.isEmpty ? nil : username, nil)
    }

    // MARK: Shared TLS / Transport / Naming

    private static func parseTLS(
        from raw: RawURIComponents,
        security: String?,
        defaultEnabled: Bool
    ) -> TLSConfig? {
        let securityValue = security?.lowercased() ?? ""
        if securityValue == "none" || securityValue == "false" {
            return nil
        }
        let enabled = defaultEnabled
            || securityValue == "tls"
            || securityValue == "reality"
            || raw.value("pbk") != nil
        guard enabled else { return nil }
        return buildTLSConfig(from: raw)
    }

    private static func buildTLSConfig(from raw: RawURIComponents) -> TLSConfig {
        TLSConfig(
            enabled: true,
            serverName: raw.value("sni", "servername", "peer"),
            insecure: ParsingSupport.parseBool(
                raw.value("allowInsecure", "allow_insecure", "insecure", "skip-cert-verify")
            ) ?? false,
            alpn: ParsingSupport.parseCSVList(raw.values("alpn")),
            fingerprint: raw.value("fp", "fingerprint"),
            realityPublicKey: raw.value("pbk", "publicKey", "public_key"),
            realityShortID: raw.value("sid", "shortId", "short_id"),
            realityMLKEM768: raw.value("pqv", "mlkem768")
        )
    }

    private static func parseTransport(from raw: RawURIComponents) -> TransportConfig? {
        let rawType = raw.value("type", "network")
        let path = raw.value("path")
        let host = raw.value("host")
        let serviceName = raw.value("serviceName", "service_name")
        let mode = raw.value("mode")
        let extra = raw.value("extra")

        guard rawType != nil
            || path != nil
            || host != nil
            || serviceName != nil
            || mode != nil
            || extra != nil else {
            return nil
        }

        let type = ParsingSupport.normalizeTransportType(rawType ?? "tcp")
        return TransportConfig(
            type: type,
            path: path,
            host: host,
            serviceName: serviceName,
            headers: nil,
            xhttpMode: type == "xhttp" ? mode : nil,
            xhttpExtraJSON: type == "xhttp" ? extra.map(ParsingSupport.decodeNestedIfNeeded) : nil
        )
    }

    private static func nodeName(
        raw: RawURIComponents,
        defaultName: String?,
        proto: ProxyProtocol,
        server: String,
        port: Int
    ) -> String {
        if let fragment = ParsingSupport.nonEmpty(raw.fragment) {
            return fragment
        }
        if let fallback = ParsingSupport.nonEmpty(defaultName) {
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
