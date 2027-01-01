// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HLGCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "HLGCore", targets: ["HLGCore"])
    ],
    targets: [
        .target(
            name: "HLGCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("VideoToolbox")
            ]
        ),
        .executableTarget(
            name: "HLGCoreVerify",
            dependencies: ["HLGCore"]
        ),
        .testTarget(
            name: "HLGCoreTests",
            dependencies: ["HLGCore"]
        )
    ]
)
