import Foundation

/// Parses WireGuard and AmneziaWG `.conf` files.
public enum WireGuardConfParser {
    private struct INISection {
        let name: String
        var entries: [(key: String, value: String)] = []
    }

    private struct ParsedPeer {
        let proto: ProxyProtocol
        let endpoint: HostPort
        let wireGuard: WireGuardConfig
    }

    public static func parse(_ text: String, defaultName: String? = nil) -> ServerNode? {
        parseAll(text, defaultNamePrefix: defaultName).first
    }

    public static func parse(text: String, defaultName: String? = nil) -> ServerNode? {
        parse(text, defaultName: defaultName)
    }

    public static func parse(conf: String, defaultName: String? = nil) -> ServerNode? {
        parse(conf, defaultName: defaultName)
    }

    public static func parseAll(_ text: String, defaultNamePrefix: String? = nil) -> [ServerNode] {
        let sections = parseSections(text)
        guard let interface = sections.first(where: { $0.name == "interface" }) else {
            return []
        }
        let peers = sections.filter { $0.name == "peer" }
        guard !peers.isEmpty else { return [] }

        let interfaceMap = dictionary(from: interface.entries)
        let interfaceAddresses = interface.entries
            .filter { $0.key == "address" }
            .map(\.value)

        var parsed: [ParsedPeer] = []
        for peer in peers {
            let peerMap = dictionary(from: peer.entries)
            let peerAddresses = peer.entries
                .filter { $0.key == "address" }
                .map(\.value)
            if let item = parsePeer(
                interface: interfaceMap,
                interfaceAddresses: interfaceAddresses,
                peer: peerMap,
                peerAddresses: peerAddresses
            ) {
                parsed.append(item)
            }
        }
        guard !parsed.isEmpty else { return [] }

        return parsed.enumerated().map { index, item in
            let baseName: String
            if let prefix = ParsingSupport.nonEmpty(defaultNamePrefix) {
                baseName = prefix
            } else {
                baseName = ParsingSupport.protocolLabel(item.proto)
            }
            let name = parsed.count > 1 ? "\(baseName) \(index + 1)" : baseName
            return ServerNode(
                name: name,
                proto: item.proto,
                server: item.endpoint.host,
                port: item.endpoint.port,
                wireGuard: item.wireGuard
            )
        }
    }

    public static func looksLikeConfig(_ text: String) -> Bool {
        let sections = parseSections(text)
        return sections.contains(where: { $0.name == "interface" })
            && sections.contains(where: { $0.name == "peer" })
    }

    // MARK: - INI Parsing

    private static func parseSections(_ text: String) -> [INISection] {
        var normalized = text
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }

        var sections: [INISection] = []
        var currentIndex: Int? = nil

        for rawLine in normalized.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix(";") else {
                continue
            }

            if line.hasPrefix("["), line.hasSuffix("]") {
                let name = line.dropFirst().dropLast()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if name == "interface", let existing = sections.firstIndex(where: { $0.name == "interface" }) {
                    currentIndex = existing
                } else {
                    sections.append(INISection(name: name))
                    currentIndex = sections.count - 1
                }
                continue
            }

            guard let index = currentIndex,
                  let equalsIndex = line.firstIndex(of: "=") else {
                continue
            }
            let key = line[..<equalsIndex]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            var value = String(line[line.index(after: equalsIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !["i1", "i2", "i3", "i4", "i5"].contains(key) {
                value = stripInlineComment(from: value)
            }
            guard !key.isEmpty else { continue }
            sections[index].entries.append((key: key, value: value))
        }
        return sections
    }

    private static func stripInlineComment(from value: String) -> String {
        guard let commentIndex = value.indices.first(where: { index in
            guard value[index] == "#" || value[index] == ";" else { return false }
            if index == value.startIndex { return true }
            return value[value.index(before: index)].isWhitespace
        }) else {
            return value
        }
        return String(value[..<commentIndex])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func dictionary(from entries: [(key: String, value: String)]) -> [String: String] {
        var result: [String: String] = [:]
        for entry in entries {
            result[entry.key] = entry.value
        }
        return result
    }

    // MARK: - Peer Extraction

    private static func parsePeer(
        interface: [String: String],
        interfaceAddresses: [String],
        peer: [String: String],
        peerAddresses: [String]
    ) -> ParsedPeer? {
        var merged = interface
        for (key, value) in peer {
            merged[key] = value
        }

        guard let privateKey = ParsingSupport.nonEmpty(merged["privatekey"]),
              let publicKey = ParsingSupport.nonEmpty(merged["publickey"]),
              let endpointValue = ParsingSupport.nonEmpty(merged["endpoint"]),
              let endpoint = HostPortParser.parse(endpointValue, defaultPort: 51820) else {
            return nil
        }

        let addressValues = interfaceAddresses.isEmpty ? peerAddresses : interfaceAddresses
        let localAddresses = ParsingSupport.parseAddressList(addressValues)

        let reservedRaw = ParsingSupport.nonEmpty(merged["reserved"])
        let wireGuard = WireGuardConfig(
            privateKey: privateKey,
            peerPublicKey: publicKey,
            preSharedKey: ParsingSupport.nonEmpty(merged["presharedkey"]),
            localAddresses: localAddresses,
            mtu: ParsingValue.int(merged["mtu"]),
            reserved: ParsingSupport.byteList(from: reservedRaw),
            jc: ParsingValue.int(merged["jc"]),
            jmin: ParsingValue.int(merged["jmin"]),
            jmax: ParsingValue.int(merged["jmax"]),
            s1: ParsingValue.int(merged["s1"]),
            s2: ParsingValue.int(merged["s2"]),
            s3: ParsingValue.int(merged["s3"]),
            s4: ParsingValue.int(merged["s4"]),
            h1: ParsingSupport.nonEmpty(merged["h1"]),
            h2: ParsingSupport.nonEmpty(merged["h2"]),
            h3: ParsingSupport.nonEmpty(merged["h3"]),
            h4: ParsingSupport.nonEmpty(merged["h4"]),
            i1: ParsingSupport.nonEmpty(merged["i1"]),
            i2: ParsingSupport.nonEmpty(merged["i2"]),
            i3: ParsingSupport.nonEmpty(merged["i3"]),
            i4: ParsingSupport.nonEmpty(merged["i4"]),
            i5: ParsingSupport.nonEmpty(merged["i5"])
        )

        return ParsedPeer(
            proto: wireGuard.isAmneziaWG ? .amneziawg : .wireguard,
            endpoint: endpoint,
            wireGuard: wireGuard
        )
    }
}
