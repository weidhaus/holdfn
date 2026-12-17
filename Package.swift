// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "holdfn",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.9.0"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.15.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
    ],
    targets: [
        // llama.cpp, for Translate's own model. The release's prebuilt
        // xcframework, pinned by tag and checksum: it carries its Metal
        // kernels compiled in, which `swift build` (release.sh) cannot do
        // for a source package. Embedded beside Sparkle (`Install`).
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13413/llama-b13413-xcframework.zip",
            checksum: "ffb5d6fafedef395e5859ed4600485251bbfbc3b9d36fc86aa3306aef66b9e30"
        ),
        .executableTarget(
            name: "holdfn",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "Sparkle", package: "Sparkle"),
                "llama",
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
