// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NativeVPN",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SharedIPC", targets: ["SharedIPC"]),
        .library(name: "VPNCore", targets: ["VPNCore"]),
        .executable(name: "nativevpn-mcp", targets: ["NativeVPNMCP"]),
        .executable(name: "nativevpnd", targets: ["NativeVPNDaemon"]),
        .executable(name: "NativeVPNApp", targets: ["NativeVPNApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.3"),
    ],
    targets: [
        .target(name: "AgentIPC"),
        .executableTarget(name: "NativeVPNMCP", dependencies: ["AgentIPC"]),
        .target(
            name: "SharedIPC",
            dependencies: [],
            path: "Sources/SharedIPC"
        ),
        .target(
            name: "VPNCore",
            dependencies: [
                "SharedIPC",
                "AgentIPC",
                .product(name: "Yams", package: "Yams"),
            ],
            path: "Sources/VPNCore"
        ),
        .executableTarget(
            name: "NativeVPNDaemon",
            dependencies: [
                "SharedIPC",
                "VPNCore",
            ],
            path: "Sources/NativeVPNDaemon"
        ),
        .executableTarget(
            name: "NativeVPNApp",
            dependencies: [
                "AgentIPC",
                "SharedIPC",
                "VPNCore",
            ],
            path: "Sources/NativeVPNApp"
        ),
        .executableTarget(
            name: "VPNCoreTestRunner",
            dependencies: [
                "AgentIPC",
                "SharedIPC",
                "VPNCore",
            ],
            path: "Tests/VPNCoreTests"
        ),
    ]
)
