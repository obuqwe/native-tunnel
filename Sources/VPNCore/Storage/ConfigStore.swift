import Foundation

public enum ConfigStoreError: Error, LocalizedError, Equatable, Sendable {
    case invalidConfiguration(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message):
            return "Invalid NativeVPN configuration: \(message)"
        }
    }
}

/// Persists `NativeVPNConfig` as an atomically replaced JSON file with owner-only
/// (`0600`) permissions.
public struct ConfigStore: Sendable {
    public static let shared = ConfigStore()

    public static var defaultFileURL: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(
            fileURLWithPath: NSHomeDirectory(),
            isDirectory: true
        ).appendingPathComponent("Library/Application Support", isDirectory: true)

        return base
            .appendingPathComponent("NativeVPN", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    public static var defaultURL: URL {
        defaultFileURL
    }

    public let fileURL: URL

    public init(fileURL: URL = ConfigStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public init(path: String) {
        self.fileURL = URL(fileURLWithPath: path)
    }

    public var configExists: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    /// Saves atomically and enforces `0600` permissions on the resulting file.
    public func save(_ config: NativeVPNConfig) throws {
        let fileManager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        let directoryExisted = fileManager.fileExists(atPath: directory.path)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: nil
        )
        if !directoryExisted {
            try? fileManager.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)

        try data.write(to: fileURL, options: [.atomic])
        try fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
    }

    /// Loads the persisted configuration. Returns a fresh default configuration
    /// when no file exists yet; throws when an existing file is corrupt.
    public func load() throws -> NativeVPNConfig {
        try loadIfExists() ?? NativeVPNConfig()
    }

    public func loadIfExists() throws -> NativeVPNConfig? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let data = try Data(contentsOf: fileURL)
        if data.isEmpty {
            return NativeVPNConfig()
        }

        do {
            return try JSONDecoder().decode(NativeVPNConfig.self, from: data)
        } catch {
            throw ConfigStoreError.invalidConfiguration(error.localizedDescription)
        }
    }

    public func loadOrDefault() -> NativeVPNConfig {
        (try? load()) ?? NativeVPNConfig()
    }
}
