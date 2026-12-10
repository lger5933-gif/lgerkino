// swift-tools-version:5.9
// Vendored copy of KSPlayer 2.3.4 (GPL-3.0, see LICENSE) with Lgerkino frame-interpolation hooks:
//   - KSOptions.videoFrameTap / isAudioMasterClock
//   - MetalPlayView hands hardware-decoded frames to the tap
//   - MEPlayerItem reports whether the master clock is the audio clock
// Dependencies are identical to upstream 2.3.4 (FFmpegKit resolved from 6.1.3 up to the next major).
import PackageDescription

let package = Package(
    name: "KSPlayer",
    defaultLocalization: "en",
    platforms: [.macOS(.v10_15), .macCatalyst(.v13), .iOS(.v13), .tvOS(.v13),
                .visionOS(.v1)],
    products: [
        .library(
            name: "KSPlayer",
            targets: ["KSPlayer"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/kingslay/FFmpegKit.git", from: "6.1.3"),
    ],
    targets: [
        .target(
            name: "KSPlayer",
            dependencies: [
                .product(name: "FFmpegKit", package: "FFmpegKit"),
                "DisplayCriteria",
            ],
            resources: [.process("Metal/Shaders.metal")],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .target(
            name: "DisplayCriteria"
        ),
    ]
)
