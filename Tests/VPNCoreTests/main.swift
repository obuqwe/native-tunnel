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

t.test("Updater · prefer native assets and reject packages for other hardware") {
    let names = ["Native-macos-x86_64.zip", "Native-universal.zip", "Native-macos-arm64.zip"]
    try t.expectEqual(PackageArchitecture.arm64.selectedIndex(in: names, suffix: ".zip"), 2)
    try t.expectEqual(PackageArchitecture.intel.selectedIndex(in: names, suffix: ".zip"), 0)
    try t.expectEqual(PackageArchitecture.arm64.selectedIndex(in: [names[0]], suffix: ".zip"), nil)
    try t.expectEqual(PackageArchitecture.intel.selectedIndex(in: [names[2]], suffix: ".zip"), nil)
    try t.expectEqual(PackageArchitecture.arm64.selectedIndex(in: [names[0], names[1]], suffix: ".zip"), 1)
    try t.expectEqual(PackageArchitecture.arm64.selectedIndex(in: names, suffix: ".dmg"), nil)
}

t.test("Updater · check Mach-O slices without running the downloaded program") {
    let file = URL(fileURLWithPath: CommandLine.arguments[0])
    #if arch(arm64)
    try t.expect(PackageArchitecture.arm64.supports(file))
    try t.expectEqual(PackageArchitecture.host, .arm64)
    #else
    try t.expect(PackageArchitecture.intel.supports(file))
    #endif
    try t.expect(!PackageArchitecture.host.supports(URL(fileURLWithPath: "/dev/null")))
}

runAgentTests(t)

t.finish()
