// Compile with the real ProcessSupervisor and without the production NetworkRecovery.
import Darwin
import Foundation
import SharedIPC

final class NetworkRecovery: Sendable {
    let activeInterface: String? = nil
    func setCallbacks(log: (String) -> Void, onNetworkOrWakeChanged: () -> Void) {}
    func recoverIfNeeded() -> Bool { false }
    func activateSession(systemProxyEnabled: Bool, tunMode: Bool, proxyPort: Int?) throws {}
    func cleanupAfterStop() {}
    func detectSystemUpstreamDNS() -> String? { "127.0.0.1" }
}

enum Failure: Error {
    case check(String)
}

func verifyRecovery() throws {
    let directory = CommandLine.arguments[1]
    let port = CommandLine.arguments[2]
    let engine = directory + "/engine"
    let supervisor = try ProcessSupervisor(
        singBoxPath: engine, runDir: directory + "/run", ruleSetsDir: directory + "/rules",
        networkRecovery: NetworkRecovery()
    )
    defer { supervisor.stop() }
    let base = """
        {"inbounds":[{"type":"tun"}],
         "route":{"rules":[{"action":"sniff"},{"action":"hijack-dns"},{"ip_is_private":true,"outbound":"direct"}]},
         "experimental":{"clash_api":{"external_controller":"127.0.0.1:\(port)"}}}
        """
    let initial = try supervisor.start(StartPayload(configJSON: Data(base.utf8)))
    guard let version = initial.routeVersion else { throw Failure.check("No route version") }
    let permanent = URL(fileURLWithPath: directory + "/run/active.json")
    let original = try Data(contentsOf: permanent)
    func apply(_ seconds: TimeInterval) throws -> UUID {
        let rule = TemporaryRoute(
            id: UUID(), owner: UUID(), executable: "/bin/sh", domains: ["example.test"],
            expiresAt: Date().addingTimeInterval(seconds))
        try supervisor.applyTemporary(rule, expected: version)
        guard supervisor.status().temporaryRoute == rule else { throw Failure.check("Missing lease") }
        return rule.id
    }
    func expectRestored() throws {
        for _ in 0..<100 {
            let status = supervisor.status()
            if status.temporaryRoute == nil, status.isRunning, status.routeUnconfirmed == false,
                status.routeVersion == version, try Data(contentsOf: permanent) == original
            {
                return
            }
            usleep(100_000)
        }
        throw Failure.check("Permanent profile was not restored")
    }

    let id = try apply(900)
    try supervisor.removeTemporary(UUID())
    guard supervisor.status().temporaryRoute?.id == id else { throw Failure.check("Removed unrelated lease") }
    // Cause posix_spawn to fail on rollback, then make the test double available again.
    try FileManager.default.moveItem(atPath: engine, toPath: engine + ".offline")
    do {
        try supervisor.removeTemporary(id)
        throw Failure.check("Unexpected rollback success")
    } catch ProcessSupervisorError.processSpawnFailed {
        let failed = supervisor.status()
        guard failed.routeUnconfirmed == true, !failed.isRunning, failed.lastError != nil else {
            throw Failure.check("Missing failure status")
        }
    }
    try FileManager.default.moveItem(atPath: engine + ".offline", toPath: engine)
    try expectRestored()
    print("PASS early removal retries after spawn failure")
    _ = try apply(2)
    try expectRestored()
    print("PASS expiry without GUI or MCP")
    _ = try apply(900)
    guard let pid = supervisor.status().corePID, kill(pid, SIGTERM) == 0 else {
        throw Failure.check("Could not stop test child")
    }
    try expectRestored()
    print("PASS crash recovery uses permanent profile")
}

try verifyRecovery()
