import Foundation
import VPNCore

if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--agent-fixture" {
    try await serveAgentFixture(CommandLine.arguments[2])
}

let t = TestRunner.shared

print("Running VPNCoreTestRunner...")

t.test("CoreModels.stripDynamicCounters") {
    let stripped = ServerNode.stripDynamicCounters(from: "🇩🇪 DE-1 [Load: 48%] 120ms")
    try t.expectEqual(stripped, "🇩🇪 DE-1")
}

print("\n[Subscription & HWID Tests]")
runSubscriptionTests(t)

print("\n[Compiler, Sanitizer & Sing-box Check Tests]")
runCompilerAndSanitizerTests(t)

print("\n[Kill Switch & IPC Compatibility Tests]")
runKillSwitchProtocolTests(t)

print("\n[External Config Importer Tests]")
runExternalImportTests(t)

print("\n[Traffic Usage Ledger Tests]")
runTrafficUsageTests(t)

runAgentTests(t)

t.finish()
