import Foundation

public enum ClashAPIError: Error, LocalizedError, Equatable, Sendable {
    case invalidBaseURL
    case invalidRequestURL
    case encodingFailed(String)
    case transport(String)
    case invalidResponse
    case httpStatus(code: Int, body: String?)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Clash API base URL is invalid"
        case .invalidRequestURL:
            return "Failed to construct Clash API request URL"
        case .encodingFailed(let message):
            return "Failed to encode Clash API request: \(message)"
        case .transport(let message):
            return "Clash API transport error: \(message)"
        case .invalidResponse:
            return "Clash API returned a non-HTTP response"
        case .httpStatus(let code, let body):
            if let body, !body.isEmpty {
                return "Clash API returned HTTP \(code): \(body)"
            }
            return "Clash API returned HTTP \(code)"
        case .decodingFailed(let message):
            return "Failed to decode Clash API response: \(message)"
        }
    }
}

public struct ClashDelayHistory: Codable, Hashable, Sendable {
    public var time: String?
    public var delay: Int?

    public init(time: String? = nil, delay: Int? = nil) {
        self.time = time
        self.delay = delay
    }

    private enum CodingKeys: String, CodingKey {
        case time
        case delay
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.time = decodeFlexibleString(from: container, forKey: .time)
        self.delay = decodeFlexibleInt(from: container, forKey: .delay)
    }
}

public struct ClashProxyInfo: Codable, Hashable, Sendable {
    public var name: String?
    public var type: String?
    public var alive: Bool?
    public var udp: Bool?
    public var now: String?
    public var all: [String]?
    public var history: [ClashDelayHistory]

    public init(
        name: String? = nil,
        type: String? = nil,
        alive: Bool? = nil,
        udp: Bool? = nil,
        now: String? = nil,
        all: [String]? = nil,
        history: [ClashDelayHistory] = []
    ) {
        self.name = name
        self.type = type
        self.alive = alive
        self.udp = udp
        self.now = now
        self.all = all
        self.history = history
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case type
        case alive
        case udp
        case now
        case all
        case history
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = decodeFlexibleString(from: container, forKey: .name)
        self.type = decodeFlexibleString(from: container, forKey: .type)
        self.alive = try? container.decodeIfPresent(Bool.self, forKey: .alive)
        self.udp = try? container.decodeIfPresent(Bool.self, forKey: .udp)
        self.now = decodeFlexibleString(from: container, forKey: .now)
        self.all = try? container.decodeIfPresent([String].self, forKey: .all)
        self.history = (try? container.decodeIfPresent([ClashDelayHistory].self, forKey: .history)) ?? []
    }
}

public struct ClashConnectionMetadata: Codable, Hashable, Sendable {
    public var network: String?
    public var type: String?
    public var sourceIP: String?
    public var sourcePort: String?
    public var destinationIP: String?
    public var destinationPort: String?
    public var host: String?
    public var dnsMode: String?
    public var processPath: String?
    public var process: String?
    public var uid: Int?
    public var specialProxy: String?
    public var specialRules: String?

    public init(
        network: String? = nil,
        type: String? = nil,
        sourceIP: String? = nil,
        sourcePort: String? = nil,
        destinationIP: String? = nil,
        destinationPort: String? = nil,
        host: String? = nil,
        dnsMode: String? = nil,
        processPath: String? = nil,
        process: String? = nil,
        uid: Int? = nil,
        specialProxy: String? = nil,
        specialRules: String? = nil
    ) {
        self.network = network
        self.type = type
        self.sourceIP = sourceIP
        self.sourcePort = sourcePort
        self.destinationIP = destinationIP
        self.destinationPort = destinationPort
        self.host = host
        self.dnsMode = dnsMode
        self.processPath = processPath
        self.process = process
        self.uid = uid
        self.specialProxy = specialProxy
        self.specialRules = specialRules
    }

    private enum CodingKeys: String, CodingKey {
        case network
        case type
        case sourceIP
        case sourcePort
        case destinationIP
        case destinationPort
        case host
        case dnsMode
        case processPath
        case process
        case uid
        case specialProxy
        case specialRules
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.network = decodeFlexibleString(from: container, forKey: .network)
        self.type = decodeFlexibleString(from: container, forKey: .type)
        self.sourceIP = decodeFlexibleString(from: container, forKey: .sourceIP)
        self.sourcePort = decodeFlexibleString(from: container, forKey: .sourcePort)
        self.destinationIP = decodeFlexibleString(from: container, forKey: .destinationIP)
        self.destinationPort = decodeFlexibleString(from: container, forKey: .destinationPort)
        self.host = decodeFlexibleString(from: container, forKey: .host)
        self.dnsMode = decodeFlexibleString(from: container, forKey: .dnsMode)
        self.processPath = decodeFlexibleString(from: container, forKey: .processPath)
        self.process = decodeFlexibleString(from: container, forKey: .process)
        self.uid = decodeFlexibleInt(from: container, forKey: .uid)
        self.specialProxy = decodeFlexibleString(from: container, forKey: .specialProxy)
        self.specialRules = decodeFlexibleString(from: container, forKey: .specialRules)
    }
}

public struct ClashConnection: Codable, Hashable, Sendable {
    public var id: String
    public var metadata: ClashConnectionMetadata
    public var upload: Int64
    public var download: Int64
    public var start: String?
    public var chains: [String]
    public var rule: String?
    public var rulePayload: String?

    public init(
        id: String,
        metadata: ClashConnectionMetadata = ClashConnectionMetadata(),
        upload: Int64 = 0,
        download: Int64 = 0,
        start: String? = nil,
        chains: [String] = [],
        rule: String? = nil,
        rulePayload: String? = nil
    ) {
        self.id = id
        self.metadata = metadata
        self.upload = upload
        self.download = download
        self.start = start
        self.chains = chains
        self.rule = rule
        self.rulePayload = rulePayload
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case metadata
        case upload
        case download
        case start
        case chains
        case rule
        case rulePayload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = decodeFlexibleString(from: container, forKey: .id) ?? ""
        self.metadata = (try? container.decodeIfPresent(ClashConnectionMetadata.self, forKey: .metadata))
            ?? ClashConnectionMetadata()
        self.upload = decodeFlexibleInt64(from: container, forKey: .upload) ?? 0
        self.download = decodeFlexibleInt64(from: container, forKey: .download) ?? 0
        self.start = decodeFlexibleString(from: container, forKey: .start)
        self.chains = (try? container.decodeIfPresent([String].self, forKey: .chains)) ?? []
        self.rule = decodeFlexibleString(from: container, forKey: .rule)
        self.rulePayload = decodeFlexibleString(from: container, forKey: .rulePayload)
    }
}

public struct ClashTrafficTotals: Codable, Hashable, Sendable {
    public var downloadTotal: Int64
    public var uploadTotal: Int64

    public init(downloadTotal: Int64 = 0, uploadTotal: Int64 = 0) {
        self.downloadTotal = downloadTotal
        self.uploadTotal = uploadTotal
    }

    private enum CodingKeys: String, CodingKey {
        case downloadTotal
        case uploadTotal
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.downloadTotal = decodeFlexibleInt64(from: container, forKey: .downloadTotal) ?? 0
        self.uploadTotal = decodeFlexibleInt64(from: container, forKey: .uploadTotal) ?? 0
    }
}

public struct ClashConnectionsSnapshot: Codable, Hashable, Sendable {
    public var downloadTotal: Int64
    public var uploadTotal: Int64
    public var connections: [ClashConnection]
    public var memory: UInt64?

    public init(
        downloadTotal: Int64 = 0,
        uploadTotal: Int64 = 0,
        connections: [ClashConnection] = [],
        memory: UInt64? = nil
    ) {
        self.downloadTotal = downloadTotal
        self.uploadTotal = uploadTotal
        self.connections = connections
        self.memory = memory
    }

    private enum CodingKeys: String, CodingKey {
        case downloadTotal
        case uploadTotal
        case connections
        case memory
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.downloadTotal = decodeFlexibleInt64(from: container, forKey: .downloadTotal) ?? 0
        self.uploadTotal = decodeFlexibleInt64(from: container, forKey: .uploadTotal) ?? 0
        self.connections = (try? container.decodeIfPresent([ClashConnection].self, forKey: .connections)) ?? []
        if let memory = decodeFlexibleInt64(from: container, forKey: .memory), memory >= 0 {
            self.memory = UInt64(memory)
        } else {
            self.memory = nil
        }
    }
}

/// Lightweight Clash API client for the loopback controller exposed by sing-box.
public final class ClashAPIClient: @unchecked Sendable {
    public let baseURL: URL
    private let secret: String
    private let session: URLSession

    public init(
        baseURL: URL,
        secret: String,
        session: URLSession = .shared
    ) {
        self.baseURL = baseURL
        self.secret = secret
        self.session = session
    }

    public convenience init(
        port: Int,
        secret: String,
        session: URLSession = .shared
    ) {
        let url = URL(string: "http://127.0.0.1:\(port)")
            ?? URL(string: "http://127.0.0.1:9090")!
        self.init(baseURL: url, secret: secret, session: session)
    }

    // MARK: - API Methods

    public func selectProxy(group: String, proxy: String) async throws {
        let body: Data
        do {
            body = try JSONSerialization.data(
                withJSONObject: ["name": proxy],
                options: []
            )
        } catch {
            throw ClashAPIError.encodingFailed(error.localizedDescription)
        }
        let request = try makeRequest(
            method: "PUT",
            pathSegments: ["proxies", group],
            body: body,
            contentType: "application/json"
        )
        _ = try await perform(request)
    }

    public func testDelay(
        proxy: String,
        url: String,
        timeoutMs: Int
    ) async throws -> Int {
        let request = try makeRequest(
            method: "GET",
            pathSegments: ["proxies", proxy, "delay"],
            queryItems: [
                URLQueryItem(name: "url", value: url),
                URLQueryItem(name: "timeout", value: String(timeoutMs)),
            ]
        )
        let data = try await perform(request)
        let response: DelayResponse
        do {
            response = try JSONDecoder().decode(DelayResponse.self, from: data)
        } catch {
            throw ClashAPIError.decodingFailed(error.localizedDescription)
        }
        return response.delay
    }

    public func fetchConnections(timeout: TimeInterval? = nil) async throws -> ClashConnectionsSnapshot {
        var request = try makeRequest(method: "GET", pathSegments: ["connections"])
        if let timeout { request.timeoutInterval = timeout }
        let data = try await perform(request)
        do {
            return try JSONDecoder().decode(ClashConnectionsSnapshot.self, from: data)
        } catch {
            throw ClashAPIError.decodingFailed(error.localizedDescription)
        }
    }

    /// Lightweight fetch that decodes only cumulative `downloadTotal` / `uploadTotal`
    /// from `/connections`, skipping per-connection array allocation.
    public func fetchTrafficTotals() async throws -> ClashTrafficTotals {
        let request = try makeRequest(method: "GET", pathSegments: ["connections"])
        let data = try await perform(request)
        do {
            return try JSONDecoder().decode(ClashTrafficTotals.self, from: data)
        } catch {
            throw ClashAPIError.decodingFailed(error.localizedDescription)
        }
    }

    public func closeAllConnections() async throws {
        let request = try makeRequest(method: "DELETE", pathSegments: ["connections"])
        _ = try await perform(request)
    }

    public func fetchProxies() async throws -> [String: ClashProxyInfo] {
        let request = try makeRequest(method: "GET", pathSegments: ["proxies"])
        let data = try await perform(request)

        do {
            let envelope = try JSONDecoder().decode(ClashProxiesEnvelope.self, from: data)
            return envelope.proxies
        } catch {
            // Some Clash-compatible implementations return the map directly.
            if let direct = try? JSONDecoder().decode([String: ClashProxyInfo].self, from: data) {
                return direct
            }
            throw ClashAPIError.decodingFailed(error.localizedDescription)
        }
    }

    // MARK: - Request Plumbing

    private func makeRequest(
        method: String,
        pathSegments: [String],
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = nil
    ) throws -> URLRequest {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        guard let scheme = components?.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components?.host,
              !host.isEmpty else {
            throw ClashAPIError.invalidBaseURL
        }

        var basePath = components?.percentEncodedPath ?? ""
        if basePath == "/" {
            basePath = ""
        } else {
            while basePath.hasSuffix("/") {
                basePath.removeLast()
            }
        }
        if !basePath.isEmpty, !basePath.hasPrefix("/") {
            basePath = "/" + basePath
        }

        let encodedSegments = pathSegments.map(Self.percentEncodePathSegment)
        let requestPath = basePath + "/" + encodedSegments.joined(separator: "/")
        components?.percentEncodedPath = requestPath
        components?.queryItems = queryItems.isEmpty ? nil : queryItems

        guard let url = components?.url else {
            throw ClashAPIError.invalidRequestURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
        }
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ClashAPIError.transport(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClashAPIError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let body = data.isEmpty
                ? nil
                : String(data: data.prefix(2048), encoding: .utf8)
            throw ClashAPIError.httpStatus(code: httpResponse.statusCode, body: body)
        }
        return data
    }

    private static func percentEncodePathSegment(_ segment: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }
}

// MARK: - Decoding Helpers

private struct DelayResponse: Decodable {
    let delay: Int
}

private struct ClashProxiesEnvelope: Decodable {
    let proxies: [String: ClashProxyInfo]
}

private func decodeFlexibleString<K: CodingKey>(
    from container: KeyedDecodingContainer<K>,
    forKey key: K
) -> String? {
    if let string = try? container.decodeIfPresent(String.self, forKey: key) {
        return string
    }
    if let integer = try? container.decodeIfPresent(Int64.self, forKey: key) {
        return String(integer)
    }
    if let double = try? container.decodeIfPresent(Double.self, forKey: key) {
        return String(double)
    }
    return nil
}

private func decodeFlexibleInt<K: CodingKey>(
    from container: KeyedDecodingContainer<K>,
    forKey key: K
) -> Int? {
    if let integer = try? container.decodeIfPresent(Int.self, forKey: key) {
        return integer
    }
    if let string = try? container.decodeIfPresent(String.self, forKey: key) {
        return Int(string)
    }
    if let double = try? container.decodeIfPresent(Double.self, forKey: key) {
        return Int(double)
    }
    return nil
}

private func decodeFlexibleInt64<K: CodingKey>(
    from container: KeyedDecodingContainer<K>,
    forKey key: K
) -> Int64? {
    if let integer = try? container.decodeIfPresent(Int64.self, forKey: key) {
        return integer
    }
    if let string = try? container.decodeIfPresent(String.self, forKey: key) {
        return Int64(string)
    }
    if let double = try? container.decodeIfPresent(Double.self, forKey: key) {
        return Int64(double)
    }
    return nil
}
