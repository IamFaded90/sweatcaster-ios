// swift-tools-version: 6.0
import PackageDescription

let package = Package(name: "ClonedVoiceRuntime", platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "FadedAICloneRuntime", targets: ["FadedAICloneRuntime"])],
    dependencies: [
        .package(
            url: "https://github.com/jkrukowski/swift-safetensors.git",
            from: "0.1.1"
        ),
        .package(
            url: "https://github.com/huggingface/swift-huggingface.git",
            from: "0.8.1"
        ),
        // Russian neural stress, from `main` of `iliasaz/ruaccent-coreml`. Both
        // packages pin swift-transformers from 1.3.0, so SPM dedups to one copy.
        // See docs/ruaccent-integration.md.
        .package(url: "https://github.com/iliasaz/ruaccent-coreml.git", branch: "main"),

        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "7c22cc6131a618302283e6c13f92e7d66e432ddc"),
        .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "1.4.0"),
        .package(url: "https://github.com/iliasaz/perth-coreml.git", branch: "main"),
        // Match Wax and the existing pinned Draw Things engine's shared Crypto major.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.7.1")
    ], targets: [
        .target(name: "ChatterboxExceptionTrap"),
        .target(
            name: "ChatterboxCoreML",
            dependencies: [
                "ChatterboxExceptionTrap",
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "Hub", package: "swift-transformers"),
                .product(name: "Safetensors", package: "swift-safetensors"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                // Product name `RUAccentCoreML`; package identity `ruaccent-coreml`.
                .product(name: "RUAccentCoreML", package: "ruaccent-coreml"),
                // Product name `PerthCoreML`; package identity `perth-coreml`.
                .product(name: "PerthCoreML", package: "perth-coreml"),
            ]
        ),
        .target(name: "FadedAICloneRuntime", dependencies: [
        .product(name: "FluidAudio", package: "FluidAudio"),
        .product(name: "Tokenizers", package: "swift-transformers"),
        "ChatterboxCoreML",
        .product(name: "PerthCoreML", package: "perth-coreml")
    ])], swiftLanguageModes: [.v5])
