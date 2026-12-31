import Darwin
import Foundation

/// Select updates for the Mac itself, including when a previous Intel build
/// is running under Rosetta on Apple silicon.
public enum PackageArchitecture: String, Sendable {
    case arm64
    case intel = "x86_64"

    public static var host: Self {
        #if arch(arm64)
            return .arm64
        #else
            var translated: Int32 = 0
            var size = MemoryLayout.size(ofValue: translated)
            let result = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
            return result == 0 && translated == 1 ? .arm64 : .intel
        #endif
    }

    public func selectedIndex(in names: [String], suffix: String) -> Int? {
        let tokens = self == .arm64 ? ["arm64", "aarch64"] : ["x86_64", "amd64", "intel"]
        var universal: Int?
        for (index, name) in names.enumerated() {
            let lower = name.lowercased()
            guard lower.hasSuffix(suffix) else { continue }
            let parts = lower.split { $0 == "-" || $0 == "." }.map(String.init)
            if tokens.contains(where: parts.contains) { return index }
            if parts.contains("universal") || parts.contains("universal2") { universal = index }
        }
        return universal
    }

    public func supports(_ executable: URL) -> Bool {
        let architectures = CFBundleCopyExecutableArchitecturesForURL(executable as CFURL) as? [Int32]
        return architectures?.contains(self == .arm64 ? CPU_TYPE_ARM64 : CPU_TYPE_X86_64) == true
    }
}
