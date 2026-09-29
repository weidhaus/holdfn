// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "holdfn",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.9.0"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.15.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
    ],
    targets: [
        .executableTarget(
            name: "holdfn",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            exclude: ["Info.plist"],
            // Stated explicitly rather than inherited from the tools version:
            // strict concurrency is the check that turns a wrong-actor bug
            // into a compile error instead of a SIGTRAP at launch.
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                // Embed Info.plist into the binary so TCC can attribute the
                // accessibility + microphone permissions to holdfn itself
                // (stable bundle-id identity) when it runs as a LaunchAgent —
                // there is no .app bundle to carry a plist.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Sources/holdfn/Info.plist",
                ]),
            ]
        ),
    ]
)
