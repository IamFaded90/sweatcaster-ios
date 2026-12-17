// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FadedAILlamaRuntime",
    platforms: [.iOS("18.0")],
    products: [.library(name: "FadedAILlamaRuntime", targets: ["FadedAILlamaRuntime"])],
    dependencies: [
        .package(url: "https://github.com/Dhafen/flash-local-swiftlet.git", revision: "de1a942241f65ac43290cecffc85d69ea5b52310")
    ],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b8668/llama-b8668-xcframework.zip",
            checksum: "639716d1e2fb47f1d4361fea9609fcd7286aff4618b2f9b8a4743c28d8ab41fb"
        ),
        .target(name: "FadedAILlamaRuntime", dependencies: [
            "llama", .product(name: "SwiftletCore", package: "flash-local-swiftlet")
        ], resources: [.copy("LICENSE"), .copy("SwiftletNotices")])
    ]
)
