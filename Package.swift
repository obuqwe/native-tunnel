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
        .executable(name: "nativevpnd", targets: ["NativeVPNDaemon"]),
        .executable(name: "NativeVPNApp", targets: ["NativeVPNApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.3"),
    ],
    targets: [
        .target(
            name: "SharedIPC",
            dependencies: [],
            path: "Sources/SharedIPC"
        ),
        .target(
            name: "VPNCore",
            dependencies: [
                "SharedIPC",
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
                "SharedIPC",
                "VPNCore",
            ],
            path: "Sources/NativeVPNApp"
        ),
        .executableTarget(
            name: "VPNCoreTestRunner",
            dependencies: [
                "SharedIPC",
                "VPNCore",
            ],
            path: "Tests/VPNCoreTests"
        ),
    ]
)
