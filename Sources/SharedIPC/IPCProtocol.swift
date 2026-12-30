import Foundation

/// Constants shared between the unprivileged GUI app and the privileged `nativevpnd` LaunchDaemon.
public enum IPCConstants {
    public static let socketDirectory = "/var/run/nativevpn"
    public static let socketPath = "/var/run/nativevpn/control.sock"
    public static let daemonSupportDir = "/Library/Application Support/NativeVPN"
    public static let daemonBinDir = "/Library/Application Support/NativeVPN/bin"
    public static let daemonRunDir = "/Library/Application Support/NativeVPN/run"
    public static let daemonRuleSetDir = "/Library/Application Support/NativeVPN/rulesets"
    public static let daemonPlistPath = "/Library/LaunchDaemons/com.nativevpn.daemon.plist"
    public static let daemonLabel = "com.nativevpn.daemon"
    public static let maxPayloadBytes = 4 * 1024 * 1024 // 4 MiB hard cap
    public static let protocolVersion = 1
}

/// Requests sent by `NativeVPNApp` to `nativevpnd` over the Unix Domain Socket.
/// Config JSON is ALWAYS transmitted by value (`configJSON: Data`), never by path, to prevent TOCTOU/symlink LPE.
public enum DaemonRequest: Codable, Sendable {
    case ping
    case status
    case start(StartPayload)
    case reload(StartPayload)
    case applyTemporary(UUID, TemporaryRoute)
    case removeTemporary(UUID)
    case stop
    case resetKillSwitch
    case recentLogs(limit: Int)
    case flushConnections
    case installRuleSet(name: String, data: Data)
}

public struct StartPayload: Codable, Sendable {
    public var configJSON: Data
    public var memoryLimitMB: Int
    public var gogc: Int
    public var enableSystemProxy: Bool
    public var systemProxyPort: Int?
    public var killSwitchEnabled: Bool?
    public var killSwitchAllowedIPs: [String]?
    public var killSwitchTunInterface: String?

    public init(
        configJSON: Data,
        memoryLimitMB: Int = 96,
        gogc: Int = 100,
        enableSystemProxy: Bool = false,
        systemProxyPort: Int? = nil,
        killSwitchEnabled: Bool? = nil,
        killSwitchAllowedIPs: [String]? = nil,
        killSwitchTunInterface: String? = nil
    ) {
        self.configJSON = configJSON
        self.memoryLimitMB = memoryLimitMB
        self.gogc = gogc
        self.enableSystemProxy = enableSystemProxy
        self.systemProxyPort = systemProxyPort
        self.killSwitchEnabled = killSwitchEnabled
        self.killSwitchAllowedIPs = killSwitchAllowedIPs
        self.killSwitchTunInterface = killSwitchTunInterface
    }
}

public struct DaemonStatus: Codable, Sendable, Equatable {
    public var routeVersion: UUID?
    public var temporaryRoute: TemporaryRoute?
    public var routeUnconfirmed: Bool?
    public var isRunning: Bool
    public var corePID: Int32?
    public var daemonPID: Int32
    public var uptimeSeconds: Double
    public var corePhysFootprintBytes: UInt64
    public var daemonPhysFootprintBytes: UInt64
    public var clashAPIPort: Int?
    public var clashAPISecret: String?
    public var activeInterface: String?
    public var lastError: String?
    public var singBoxVersion: String?
    public var killSwitchActive: Bool?

    public init(
        isRunning: Bool = false,
        corePID: Int32? = nil,
        daemonPID: Int32 = 0,
        uptimeSeconds: Double = 0,
        corePhysFootprintBytes: UInt64 = 0,
        daemonPhysFootprintBytes: UInt64 = 0,
        clashAPIPort: Int? = nil,
        clashAPISecret: String? = nil,
        activeInterface: String? = nil,
        lastError: String? = nil,
        singBoxVersion: String? = nil,
        killSwitchActive: Bool? = nil
    ) {
        self.isRunning = isRunning
        self.corePID = corePID
        self.daemonPID = daemonPID
        self.uptimeSeconds = uptimeSeconds
        self.corePhysFootprintBytes = corePhysFootprintBytes
        self.daemonPhysFootprintBytes = daemonPhysFootprintBytes
        self.clashAPIPort = clashAPIPort
        self.clashAPISecret = clashAPISecret
        self.activeInterface = activeInterface
        self.lastError = lastError
        self.singBoxVersion = singBoxVersion
        self.killSwitchActive = killSwitchActive
    }
}

public enum DaemonResponse: Codable, Sendable {
    case pong(protocolVersion: Int, daemonVersion: String)
    case ok(DaemonStatus)
    case logs([String])
    case error(code: String, message: String)
}

/// Length-prefixed (4-byte big-endian UInt32) JSON framing helper for Unix domain sockets.
public enum IPCFraming {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let payload = try JSONEncoder().encode(value)
        guard payload.count <= IPCConstants.maxPayloadBytes else {
            throw IPCFramingError.payloadTooLarge(payload.count)
        }
        var length = UInt32(payload.count).bigEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(payload)
        return frame
    }

    public static func readFrame(from fd: Int32) throws -> Data {
        let header = try readExact(fd: fd, count: 4)
        let length = header.withUnsafeBytes { ptr -> UInt32 in
            UInt32(bigEndian: ptr.loadUnaligned(as: UInt32.self))
        }
        let byteCount = Int(length)
        guard byteCount > 0, byteCount <= IPCConstants.maxPayloadBytes else {
            throw IPCFramingError.invalidFrameLength(byteCount)
        }
        return try readExact(fd: fd, count: byteCount)
    }

    public static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalSent = 0
            while totalSent < data.count {
                let sent = Darwin.write(fd, base.advanced(by: totalSent), data.count - totalSent)
                if sent < 0 {
                    if errno == EINTR { continue }
                    throw IPCFramingError.posixError(errno)
                }
                if sent == 0 {
                    throw IPCFramingError.unexpectedEOF
                }
                totalSent += sent
            }
        }
    }

    private static func readExact(fd: Int32, count: Int) throws -> Data {
        var buffer = Data(count: count)
        try buffer.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalRead = 0
            while totalRead < count {
                let n = Darwin.read(fd, base.advanced(by: totalRead), count - totalRead)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw IPCFramingError.posixError(errno)
                }
                if n == 0 {
                    throw IPCFramingError.unexpectedEOF
                }
                totalRead += n
            }
        }
        return buffer
    }
}

public enum IPCFramingError: Error, LocalizedError, Sendable {
    case payloadTooLarge(Int)
    case invalidFrameLength(Int)
    case unexpectedEOF
    case posixError(Int32)

    public var errorDescription: String? {
        switch self {
        case .payloadTooLarge(let n): return "IPC payload too large: \(n) bytes"
        case .invalidFrameLength(let n): return "Invalid IPC frame length: \(n)"
        case .unexpectedEOF: return "Unexpected EOF on IPC socket"
        case .posixError(let err): return "IPC socket POSIX error \(err): \(String(cString: strerror(err)))"
        }
    }
}

/// Internal GUI/daemon contract. No caller-supplied JSON, command, or file to load.
public struct TemporaryRoute: Codable, Equatable, Sendable {
    public let id: UUID
    public let owner: UUID
    public let executable: String
    public let domains: [String]
    public let expiresAt: Date
    public init(id: UUID, owner: UUID, executable: String, domains: [String], expiresAt: Date) {
        self.id = id
        self.owner = owner
        self.executable = executable
        self.domains = domains
        self.expiresAt = expiresAt
    }
}
