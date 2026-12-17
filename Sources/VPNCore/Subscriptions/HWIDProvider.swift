import CryptoKit
import Darwin
import Foundation
import IOKit

/// Produces stable hardware identifiers and subscription request headers.
///
/// System identity values are read once and cached in an immutable `Sendable`
/// value, making the provider safe to share across concurrency domains.
public struct HWIDProvider: Sendable {
    public static let shared = HWIDProvider()

    public let platformUUID: String
    public let deviceModel: String
    public let osVersion: String

    private struct SystemInfo: Sendable {
        let platformUUID: String
        let deviceModel: String
        let osVersion: String
    }

    private static let cachedSystemInfo: SystemInfo = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return SystemInfo(
            platformUUID: readPlatformUUID() ?? "",
            deviceModel: readDeviceModel() ?? "Mac",
            osVersion: osVersion
        )
    }()

    public init(
        platformUUID: String? = nil,
        deviceModel: String? = nil,
        osVersion: String? = nil
    ) {
        self.platformUUID = platformUUID ?? Self.cachedSystemInfo.platformUUID
        self.deviceModel = deviceModel ?? Self.cachedSystemInfo.deviceModel
        self.osVersion = osVersion ?? Self.cachedSystemInfo.osVersion
    }

    // MARK: - System Values

    public static func readPlatformUUID() -> String? {
        guard let matching = IOServiceMatching("IOPlatformExpertDevice") else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let unmanagedProperty = IORegistryEntryCreateCFProperty(
            service,
            kIOPlatformUUIDKey as CFString,
            kCFAllocatorDefault,
            0
        ) else {
            return nil
        }
        guard let value = unmanagedProperty.takeRetainedValue() as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func readDeviceModel() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }

        var buffer = [CChar](repeating: 0, count: size)
        let result = buffer.withUnsafeMutableBytes { rawBuffer in
            sysctlbyname("hw.model", rawBuffer.baseAddress, &size, nil, 0)
        }
        guard result == 0, size > 0 else { return nil }

        let byteCount = min(size, buffer.count)
        let bytes = buffer.prefix(byteCount)
            .prefix(while: { $0 != 0 })
            .map { UInt8(bitPattern: $0) }
        let model = String(decoding: bytes, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? nil : model
    }

    // MARK: - HWID Generation

    /// `HMAC-SHA256(IOPlatformUUID, "NativeVPN-hwid-v1")` formatted as 8-4-4-4-12.
    public static func stableHMAC(platformUUID: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data("NativeVPN-hwid-v1".utf8),
            using: SymmetricKey(data: Data(platformUUID.utf8))
        )
        return formatUUIDPrefix(Array(mac))
    }

    /// `HMAC-SHA256(IOPlatformUUID, "NativeVPN-hwid-v1|<host>")` formatted as UUID.
    public static func perDomainHMAC(platformUUID: String, host: String) -> String {
        let normalizedHost = host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let message = "NativeVPN-hwid-v1|\(normalizedHost)"
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data(message.utf8),
            using: SymmetricKey(data: Data(platformUUID.utf8))
        )
        return formatUUIDPrefix(Array(mac))
    }

    /// Mirrors `/^[a-zA-Z0-9=-]{10,64}$/`.
    public static func isValidHWID(_ value: String) -> Bool {
        guard value.count >= 10, value.count <= 64 else { return false }
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 48...57, 65...90, 97...122, 45, 61:
                continue
            default:
                return false
            }
        }
        return true
    }

    public static func sanitizedCustomHWID(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              isValidHWID(trimmed) else {
            return nil
        }
        return trimmed
    }

    public func generateHWID(
        mode: HWIDMode,
        host: String? = nil,
        customHWID: String? = nil
    ) -> String? {
        switch mode {
        case .stableHMAC:
            let uuid = platformUUID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uuid.isEmpty else { return nil }
            return Self.stableHMAC(platformUUID: uuid)
        case .perDomainHMAC:
            let uuid = platformUUID.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedHost = host?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            guard !uuid.isEmpty, !normalizedHost.isEmpty else { return nil }
            return Self.perDomainHMAC(platformUUID: uuid, host: normalizedHost)
        case .rawPlatformUUID:
            let uuid = platformUUID.trimmingCharacters(in: .whitespacesAndNewlines)
            return uuid.isEmpty ? nil : uuid
        case .custom:
            return Self.sanitizedCustomHWID(customHWID)
        case .disabled:
            return nil
        }
    }

    public func hwid(for subscription: Subscription, settings: AppSettings) -> String? {
        let mode = subscription.hwidModeOverride ?? settings.globalHWIDMode
        let customValue: String?
        if let override = subscription.customHWIDOverride,
           !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            customValue = override
        } else {
            customValue = settings.globalCustomHWID
        }
        return generateHWID(
            mode: mode,
            host: subscriptionHost(from: subscription.url),
            customHWID: customValue
        )
    }

    public func generateHWID(for subscription: Subscription, settings: AppSettings) -> String? {
        hwid(for: subscription, settings: settings)
    }

    // MARK: - Request Headers

    public static func userAgent(for subscription: Subscription) -> String {
        switch subscription.userAgentPreset {
        case .custom:
            if let custom = subscription.customUserAgent?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !custom.isEmpty {
                return custom
            }
            return UserAgentPreset.nativeVPN.rawValue
        default:
            return subscription.userAgentPreset.rawValue
        }
    }

    public static func userAgent(for settings: AppSettings) -> String {
        let preset = settings.effectiveUserAgentPreset
        switch preset {
        case .custom:
            let custom = settings.effectiveCustomUserAgent
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return custom.isEmpty ? UserAgentPreset.nativeVPN.rawValue : custom
        default:
            return preset.rawValue
        }
    }

    public func requestHeaders(for subscription: Subscription, settings: AppSettings) -> [String: String] {
        var headers: [String: String] = [
            "x-device-os": "macOS",
            "x-ver-os": osVersion,
            "x-device-model": deviceModel,
            "User-Agent": Self.userAgent(for: settings),
        ]
        if let value = hwid(for: subscription, settings: settings) {
            headers["x-hwid"] = value
        }
        return headers
    }

    // MARK: - Helpers

    private func subscriptionHost(from urlString: String?) -> String? {
        guard let urlString = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !urlString.isEmpty else {
            return nil
        }
        if let host = URL(string: urlString)?.host, !host.isEmpty {
            return host
        }

        // Tolerate URLs that `URL` rejects due to characters in the path/query.
        guard let schemeSeparator = urlString.range(of: "://") else { return nil }
        var authority = String(urlString[schemeSeparator.upperBound...])
        if let end = authority.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            authority = String(authority[..<end])
        }
        if let at = authority.lastIndex(of: "@") {
            authority = String(authority[authority.index(after: at)...])
        }
        if let colon = authority.lastIndex(of: ":"), !authority.hasPrefix("[") {
            authority = String(authority[..<colon])
        }
        return authority.isEmpty ? nil : authority
    }

    private static func formatUUIDPrefix(_ digest: [UInt8]) -> String {
        let bytes = digest.prefix(16)
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let part1 = hex.prefix(8)
        let remainder1 = hex.dropFirst(8)
        let part2 = remainder1.prefix(4)
        let remainder2 = remainder1.dropFirst(4)
        let part3 = remainder2.prefix(4)
        let remainder3 = remainder2.dropFirst(4)
        let part4 = remainder3.prefix(4)
        let part5 = remainder3.dropFirst(4)
        return "\(part1)-\(part2)-\(part3)-\(part4)-\(part5)"
    }
}
