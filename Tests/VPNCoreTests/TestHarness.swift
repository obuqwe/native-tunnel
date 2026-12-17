import Foundation
import VPNCore
import SharedIPC

public final class TestRunner: @unchecked Sendable {
    public static let shared = TestRunner()
    private var passed = 0
    private var failed = 0
    private var failures: [String] = []

    public func test(_ name: String, _ body: () throws -> Void) {
        do {
            try body()
            passed += 1
            print("  ✓ \(name)")
        } catch {
            failed += 1
            let msg = "  ✗ \(name): \(error)"
            failures.append(msg)
            print(msg)
        }
    }

    public func expect(_ condition: Bool, _ message: String = "Assertion failed", file: String = #fileID, line: Int = #line) throws {
        if !condition {
            throw TestFailure("\(file):\(line) — \(message)")
        }
    }

    public func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: String = #fileID, line: Int = #line) throws {
        if actual != expected {
            let suffix = message.isEmpty ? "" : " (\(message))"
            throw TestFailure("\(file):\(line) — expected \(expected), got \(actual)\(suffix)")
        }
    }

    public func finish() -> Never {
        print("\nSummary: \(passed) passed, \(failed) failed")
        if failed > 0 {
            fputs("FAILED TESTS:\n" + failures.joined(separator: "\n") + "\n", stderr)
            exit(1)
        }
        exit(0)
    }
}

public struct TestFailure: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}
