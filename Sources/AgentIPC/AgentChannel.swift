import CryptoKit
import Darwin
import Foundation
import Security

/// One bounded request per connection. Only sibling executables of this build
/// are peers. No daemon protocol, global configuration or credentials here.
public enum AgentChannel {
    private static let directory = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent()
    private static let path: String = {
        let hash = SHA256.hash(data: Data(directory.path.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return "/private/tmp/nativevpn-\(getuid())-\(hash).sock"
    }()

    private static func socketFD() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        if fd >= 0 { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        return fd
    }

    private static func address(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) {
            $0.copyBytes(from: path.utf8CString.map { UInt8(bitPattern: $0) })
        }
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func trusted(_ fd: Int32, sibling: String) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout.size(ofValue: token))
        guard getuid() != 0, getpeereid(fd, &uid, &gid) == 0, uid == getuid(),
            getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0
        else { return false }
        let attributes = [kSecGuestAttributeAudit as String: Data(bytes: &token, count: Int(size))]
        let flags = SecCSFlags()
        var peer: SecCode?
        var expected: SecStaticCode?
        var running: SecStaticCode?
        var actualInfo: CFDictionary?
        var expectedInfo: CFDictionary?
        let expectedURL = directory.appendingPathComponent(sibling)
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, flags, &peer) == errSecSuccess,
            let peer, SecCodeCheckValidity(peer, flags, nil) == errSecSuccess,
            SecCodeCopyStaticCode(peer, flags, &running) == errSecSuccess, let running,
            SecStaticCodeCreateWithPath(expectedURL as CFURL, flags, &expected) == errSecSuccess, let expected,
            SecCodeCopySigningInformation(running, flags, &actualInfo) == errSecSuccess,
            SecCodeCopySigningInformation(expected, flags, &expectedInfo) == errSecSuccess,
            let executable = (actualInfo as? [String: Any])?[kSecCodeInfoMainExecutable as String] as? URL,
            let actual = (actualInfo as? [String: Any])?[kSecCodeInfoUnique as String] as? Data,
            let wanted = (expectedInfo as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
        else { return false }
        return actual == wanted && executable.resolvingSymlinksInPath().path == expectedURL.path
    }

    private static func configure(_ fd: Int32, seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            _ = setsockopt(fd, SOL_SOCKET, option, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        }
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
    }

    private static func exchange(_ fd: Int32, bytes: inout Data, writing: Bool) throws {
        try bytes.withUnsafeMutableBytes { raw in
            var offset = 0
            while offset < raw.count {
                let ptr = raw.baseAddress!.advanced(by: offset)
                let n = writing ? Darwin.write(fd, ptr, raw.count - offset) : Darwin.read(fd, ptr, raw.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw AgentError("ipc_unconfirmed") }
                offset += n
            }
        }
    }

    private static func write<T: Encodable>(_ value: T, to fd: Int32) throws {
        let body = try JSONEncoder().encode(value)
        var count = UInt32(body.count).bigEndian
        var data = Data(bytes: &count, count: 4) + body
        try exchange(fd, bytes: &data, writing: true)
    }

    private static func read<T: Decodable>(_ type: T.Type, from fd: Int32) throws -> T {
        var header = Data(count: 4)
        try exchange(fd, bytes: &header, writing: false)
        let size = header.withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).bigEndian) }
        guard (1...131072).contains(size) else { throw AgentError("invalid_arguments") }
        var data = Data(count: size)
        try exchange(fd, bytes: &data, writing: false)
        return try JSONDecoder().decode(type, from: data)
    }

    public static func send(_ call: AgentCall) -> AgentReply {
        let fd = socketFD()
        guard fd >= 0 else { return .error("gui_unavailable") }
        defer { close(fd) }
        configure(fd, seconds: 120)
        guard address({ connect(fd, $0, $1) }) == 0 else { return .error("gui_unavailable") }
        guard trusted(fd, sibling: "NativeVPNApp") else { return .error("untrusted_peer") }
        do {
            try write(call, to: fd)
            return try read(AgentReply.self, from: fd)
        } catch { return .error("ipc_unconfirmed") }
    }

    public static func listen(handler: @escaping @MainActor @Sendable (AgentCall) async -> AgentReply) throws {
        let fd = socketFD()
        guard fd >= 0 else { throw AgentError("ipc_unavailable") }
        var info = stat()
        if lstat(path, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK {
            let probe = socketFD()
            if probe >= 0 {
                if address({ connect(probe, $0, $1) }) != 0 && errno == ECONNREFUSED { unlink(path) }
                close(probe)
            }
        }
        guard address({ bind(fd, $0, $1) }) == 0, Darwin.listen(fd, 8) == 0 else {
            close(fd)
            throw AgentError("ipc_unavailable")
        }
        DispatchQueue.global(qos: .utility).async {
            let slots = DispatchSemaphore(value: 8)
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 {
                    if errno == EINTR { continue }
                    break
                }
                _ = fcntl(client, F_SETFD, FD_CLOEXEC)
                guard slots.wait(timeout: .now()) == .success else {
                    close(client)
                    continue
                }
                DispatchQueue.global(qos: .utility).async {
                    configure(client, seconds: 3)
                    guard trusted(client, sibling: "nativevpn-mcp"),
                        let call = try? read(AgentCall.self, from: client)
                    else {
                        close(client)
                        slots.signal()
                        return
                    }
                    Task.detached {
                        defer {
                            close(client)
                            slots.signal()
                        }
                        let reply = await handler(call)
                        try? write(reply, to: client)
                    }
                }
            }
            close(fd)
        }
    }
}
