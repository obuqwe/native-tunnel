import Foundation
import SharedIPC

public enum SanitizerError: Error, LocalizedError, Equatable, Sendable {
    case payloadTooLarge(Int)
    case invalidJSON(String)
    case rootNotObject
    case forbiddenOutboundType(String)
    case executablePathForbidden(String)
    case forbiddenInboundType(String)
    case forbiddenInboundListen(type: String, listen: String?)
    case pathTraversal(String)
    case ruleSetPathRejected(String)
    case invalidConfiguration(String)
    case serializationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .payloadTooLarge(let bytes):
            return "Configuration payload exceeds \(IPCConstants.maxPayloadBytes) bytes (got \(bytes))"
        case .invalidJSON(let message):
            return "Configuration is not valid JSON: \(message)"
        case .rootNotObject:
            return "Configuration root must be a JSON object"
        case .forbiddenOutboundType(let type):
            return "Forbidden outbound/endpoint type: \(type)"
        case .executablePathForbidden(let key):
            return "Forbidden configuration field: \(key)"
        case .forbiddenInboundType(let type):
            return "Forbidden inbound type: \(type) (only tun and mixed are allowed)"
        case .forbiddenInboundListen(let type, let listen):
            return "Forbidden listen address for inbound '\(type)': \(listen ?? "<missing>")"
        case .pathTraversal(let path):
            return "Path traversal is forbidden: \(path)"
        case .ruleSetPathRejected(let path):
            return "Local rule_set path is outside the allowed directory: \(path)"
        case .invalidConfiguration(let message):
            return "Invalid configuration: \(message)"
        case .serializationFailed(let message):
            return "Failed to serialize sanitized configuration: \(message)"
        }
    }
}

public struct SanitizedConfigMetadata: Equatable, Sendable {
    public let clashAPIPort: Int
    public let mixedProxyPort: Int?
    public let hasTUN: Bool
    public let tunInterfaceName: String?

    public init(
        clashAPIPort: Int,
        mixedProxyPort: Int?,
        hasTUN: Bool,
        tunInterfaceName: String?
    ) {
        self.clashAPIPort = clashAPIPort
        self.mixedProxyPort = mixedProxyPort
        self.hasTUN = hasTUN
        self.tunInterfaceName = tunInterfaceName
    }
}

public struct SanitizedConfig: Equatable, Sendable {
    public let data: Data
    public let metadata: SanitizedConfigMetadata

    public init(data: Data, metadata: SanitizedConfigMetadata) {
        self.data = data
        self.metadata = metadata
    }
}

/// Security boundary enforced by the privileged `nativevpnd` daemon before launching sing-box.
public struct ConfigSanitizer: Sendable {
    public init() {}

    public func sanitize(
        _ rawData: Data,
        enforcedPort: Int,
        enforcedSecret: String,
        enforcedCachePath: String,
        allowedRuleSetDirectory: String
    ) throws -> SanitizedConfig {
        try Self.sanitize(
            rawData,
            enforcedPort: enforcedPort,
            enforcedSecret: enforcedSecret,
            enforcedCachePath: enforcedCachePath,
            allowedRuleSetDirectory: allowedRuleSetDirectory
        )
    }

    public static func sanitize(
        _ rawData: Data,
        enforcedPort: Int,
        enforcedSecret: String,
        enforcedCachePath: String,
        allowedRuleSetDirectory: String
    ) throws -> SanitizedConfig {
        guard (1...65535).contains(enforcedPort) else {
            throw SanitizerError.invalidConfiguration(
                "enforcedPort must be within 1...65535"
            )
        }
        guard rawData.count <= IPCConstants.maxPayloadBytes else {
            throw SanitizerError.payloadTooLarge(rawData.count)
        }

        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: rawData, options: [])
        } catch {
            throw SanitizerError.invalidJSON(error.localizedDescription)
        }
        guard var root = parsed as? [String: Any] else {
            throw SanitizerError.rootNotObject
        }

        // Reject executable helpers anywhere in the tree.
        try rejectExecutablePaths(in: root)

        // Reject any path traversal segment anywhere in the tree, including
        // percent-encoded and Windows-style variants.
        if let traversing = findPathTraversal(in: root) {
            throw SanitizerError.pathTraversal(traversing)
        }

        try rejectForbiddenOutbounds(in: root, key: "outbounds")
        try rejectForbiddenOutbounds(in: root, key: "endpoints")
        let inboundMetadata = try validateInbounds(in: root)

        // Remove log.output: the daemon launches sing-box with stderr captured.
        if let logValue = root["log"] {
            guard var log = logValue as? [String: Any] else {
                throw SanitizerError.invalidConfiguration("log must be an object")
            }
            log.removeValue(forKey: "output")
            root["log"] = log
        }

        // Enforce loopback Clash API and remove remote UI/CORS settings.
        var experimental = try object(
            in: root,
            key: "experimental",
            createIfMissing: true,
            displayName: "experimental"
        )
        var clashAPI = try object(
            in: experimental,
            key: "clash_api",
            createIfMissing: true,
            displayName: "experimental.clash_api"
        )
        clashAPI["external_controller"] = "127.0.0.1:\(enforcedPort)"
        clashAPI["secret"] = enforcedSecret
        clashAPI.removeValue(forKey: "external_ui")
        clashAPI.removeValue(forKey: "external_ui_download_url")
        clashAPI.removeValue(forKey: "external_ui_download_detour")
        clashAPI.removeValue(forKey: "access_control_allow_origin")
        experimental["clash_api"] = clashAPI

        var cacheFile = try object(
            in: experimental,
            key: "cache_file",
            createIfMissing: true,
            displayName: "experimental.cache_file"
        )
        cacheFile["path"] = enforcedCachePath
        experimental["cache_file"] = cacheFile
        root["experimental"] = experimental

        // Local rule-set files must stay strictly inside the daemon-owned directory.
        try validateAndRewriteLocalRuleSets(
            in: &root,
            allowedDirectory: allowedRuleSetDirectory
        )

        guard JSONSerialization.isValidJSONObject(root) else {
            throw SanitizerError.invalidConfiguration("Sanitized root is not a valid JSON object")
        }

        let output: Data
        do {
            output = try JSONSerialization.data(
                withJSONObject: root,
                options: [.sortedKeys, .withoutEscapingSlashes]
            )
        } catch {
            throw SanitizerError.serializationFailed(error.localizedDescription)
        }
        guard output.count <= IPCConstants.maxPayloadBytes else {
            throw SanitizerError.payloadTooLarge(output.count)
        }
        return SanitizedConfig(
            data: output,
            metadata: SanitizedConfigMetadata(
                clashAPIPort: enforcedPort,
                mixedProxyPort: inboundMetadata.mixedProxyPort,
                hasTUN: inboundMetadata.hasTUN,
                tunInterfaceName: inboundMetadata.tunInterfaceName
            )
        )
    }

    // MARK: - Forbidden Transports / Inbounds

    private static func rejectForbiddenOutbounds(in root: [String: Any], key: String) throws {
        guard let value = root[key] else {
            return
        }
        guard let array = value as? [Any] else {
            throw SanitizerError.invalidConfiguration("\(key) must be an array")
        }
        for (index, item) in array.enumerated() {
            guard let object = item as? [String: Any] else {
                throw SanitizerError.invalidConfiguration("\(key)[\(index)] must be an object")
            }
            let type = (object["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if type.lowercased() == "tor" || type.lowercased() == "derp" {
                throw SanitizerError.forbiddenOutboundType(type)
            }
        }
    }

    private struct InboundMetadata {
        var mixedProxyPort: Int?
        var hasTUN = false
        var tunInterfaceName: String?
    }

    private static func validateInbounds(
        in root: [String: Any]
    ) throws -> InboundMetadata {
        var metadata = InboundMetadata()
        guard let value = root["inbounds"] else {
            return metadata
        }
        guard let array = value as? [Any] else {
            throw SanitizerError.invalidConfiguration("inbounds must be an array")
        }
        for (index, item) in array.enumerated() {
            guard let object = item as? [String: Any] else {
                throw SanitizerError.invalidConfiguration("inbounds[\(index)] must be an object")
            }
            let type = (object["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let normalizedType = type.lowercased()
            guard normalizedType == "tun" || normalizedType == "mixed" else {
                throw SanitizerError.forbiddenInboundType(type)
            }
            if normalizedType == "mixed" {
                let listen = object["listen"] as? String
                guard listen == "127.0.0.1" || listen == "::1" else {
                    throw SanitizerError.forbiddenInboundListen(type: type, listen: listen)
                }
                if metadata.mixedProxyPort == nil,
                   let port = integerPort(object["listen_port"]) {
                    metadata.mixedProxyPort = port
                }
            } else if normalizedType == "tun" {
                metadata.hasTUN = true
                if metadata.tunInterfaceName == nil,
                   let rawName = object["interface_name"] as? String {
                    let name = rawName.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                    if !name.isEmpty {
                        metadata.tunInterfaceName = name
                    }
                }
            }
        }
        return metadata
    }

    private static func integerPort(_ value: Any?) -> Int? {
        let port: Int?
        if let intValue = value as? Int {
            port = intValue
        } else if let number = value as? NSNumber {
            port = number.intValue
        } else {
            port = nil
        }
        guard let port, (1...65535).contains(port) else {
            return nil
        }
        return port
    }

    // MARK: - Recursive Security Scans

    private static func rejectExecutablePaths(in value: Any) throws {
        if let dictionary = value as? [String: Any] {
            for (key, nested) in dictionary {
                if key.lowercased() == "executable_path" {
                    throw SanitizerError.executablePathForbidden(key)
                }
                try rejectExecutablePaths(in: nested)
            }
        } else if let array = value as? [Any] {
            for item in array {
                try rejectExecutablePaths(in: item)
            }
        }
    }

    private static func findPathTraversal(in value: Any) -> String? {
        if let string = value as? String {
            return containsTraversalComponent(string) ? string : nil
        }
        if let dictionary = value as? [String: Any] {
            for (key, nested) in dictionary {
                if containsTraversalComponent(key) {
                    return key
                }
                if let found = findPathTraversal(in: nested) {
                    return found
                }
            }
            return nil
        }
        if let array = value as? [Any] {
            for item in array {
                if let found = findPathTraversal(in: item) {
                    return found
                }
            }
        }
        return nil
    }

    private static func containsTraversalComponent(_ raw: String) -> Bool {
        var candidate = raw
        for _ in 0..<3 {
            if hasDotDotSegment(candidate) {
                return true
            }
            guard let decoded = candidate.removingPercentEncoding, decoded != candidate else {
                break
            }
            candidate = decoded
        }
        return false
    }

    private static func hasDotDotSegment(_ value: String) -> Bool {
        let normalized = value.replacingOccurrences(of: "\\", with: "/")
        return normalized.split(separator: "/", omittingEmptySubsequences: true)
            .contains { $0 == ".." }
    }

    // MARK: - Local Rule-Set Confinement

    private static func validateAndRewriteLocalRuleSets(
        in root: inout [String: Any],
        allowedDirectory: String
    ) throws {
        guard let routeValue = root["route"] else {
            return
        }
        guard var route = routeValue as? [String: Any] else {
            throw SanitizerError.invalidConfiguration("route must be an object")
        }
        guard let ruleSetsValue = route["rule_set"] else {
            return
        }
        guard var ruleSets = ruleSetsValue as? [Any] else {
            throw SanitizerError.invalidConfiguration("route.rule_set must be an array")
        }

        var didChange = false
        var canonicalAllowed: String?
        var resolvedAllowed: String?
        for index in ruleSets.indices {
            guard var ruleSet = ruleSets[index] as? [String: Any] else {
                throw SanitizerError.invalidConfiguration("route.rule_set[\(index)] must be an object")
            }
            let type = (ruleSet["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard type.lowercased() == "local" else {
                continue
            }
            guard let rawPath = ruleSet["path"] as? String, !rawPath.isEmpty else {
                throw SanitizerError.ruleSetPathRejected("")
            }

            if canonicalAllowed == nil {
                let allowed = try canonicalAllowedRuleSetDirectory(allowedDirectory)
                canonicalAllowed = allowed
                resolvedAllowed = URL(fileURLWithPath: allowed, isDirectory: true)
                    .resolvingSymlinksInPath()
                    .standardizedFileURL
                    .path
            }
            guard let canonicalAllowed, let resolvedAllowed else {
                throw SanitizerError.invalidConfiguration("allowedRuleSetDirectory was not resolved")
            }
            let normalizedPath = try confineLocalRuleSetPath(
                rawPath,
                lexicalAllowedDirectory: canonicalAllowed,
                resolvedAllowedDirectory: resolvedAllowed
            )
            ruleSet["path"] = normalizedPath
            ruleSets[index] = ruleSet
            didChange = true
        }

        if didChange {
            route["rule_set"] = ruleSets
            root["route"] = route
        }
    }

    private static func canonicalAllowedRuleSetDirectory(_ input: String) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/") else {
            throw SanitizerError.invalidConfiguration(
                "allowedRuleSetDirectory must be a non-empty absolute path"
            )
        }
        return URL(fileURLWithPath: trimmed, isDirectory: true)
            .standardizedFileURL
            .path
    }

    private static func confineLocalRuleSetPath(
        _ rawPath: String,
        lexicalAllowedDirectory: String,
        resolvedAllowedDirectory: String
    ) throws -> String {
        guard !rawPath.contains("\0") else {
            throw SanitizerError.ruleSetPathRejected(rawPath)
        }

        let candidateURL: URL
        if rawPath.hasPrefix("/") {
            candidateURL = URL(fileURLWithPath: rawPath).standardizedFileURL
        } else {
            candidateURL = URL(
                fileURLWithPath: lexicalAllowedDirectory,
                isDirectory: true
            )
            .appendingPathComponent(rawPath)
            .standardizedFileURL
        }

        let lexicalCandidate = candidateURL.path
        guard isStrictlyInside(lexicalCandidate, directory: lexicalAllowedDirectory) else {
            throw SanitizerError.ruleSetPathRejected(rawPath)
        }

        let resolvedCandidate = candidateURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        guard isStrictlyInside(resolvedCandidate, directory: resolvedAllowedDirectory) else {
            throw SanitizerError.ruleSetPathRejected(rawPath)
        }

        return lexicalCandidate
    }

    private static func isStrictlyInside(_ path: String, directory: String) -> Bool {
        let normalizedDirectory: String
        if directory == "/" {
            normalizedDirectory = ""
        } else if directory.hasSuffix("/") {
            normalizedDirectory = String(directory.dropLast())
        } else {
            normalizedDirectory = directory
        }
        let prefix = normalizedDirectory + "/"
        guard path.hasPrefix(prefix) else {
            return false
        }
        return path.count > prefix.count
    }

    // MARK: - Helpers

    private static func object(
        in dictionary: [String: Any],
        key: String,
        createIfMissing: Bool,
        displayName: String
    ) throws -> [String: Any] {
        guard let value = dictionary[key] else {
            if createIfMissing {
                return [:]
            }
            throw SanitizerError.invalidConfiguration("\(displayName) is missing")
        }
        guard let object = value as? [String: Any] else {
            throw SanitizerError.invalidConfiguration("\(displayName) must be an object")
        }
        return object
    }
}
