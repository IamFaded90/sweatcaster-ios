// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Only the Intel simulator test job opts out. Device builds always use the real SDK.
let intelSimulator = ProcessInfo.processInfo.environment["FADEDAI_INTEL_SIMULATOR_TESTS"] == "1"
let package = Package(name: "MusicWorkbenchRuntime", platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "MusicWorkbenchRuntime", targets: ["MusicWorkbenchRuntime"])],
    dependencies: [.package(url: "https://github.com/AudioKit/AudioKit", exact: "5.7.2")] +
        (intelSimulator ? [] : [.package(url: "https://github.com/SplitFireAI/demucs-swift", exact: "0.1.0")]),
    targets: [.target(name: "MusicWorkbenchRuntime", dependencies:
        [.product(name: "AudioKit", package: "AudioKit")] +
        (intelSimulator ? [] : [.product(name: "Demucs", package: "demucs-swift")]),
        resources: [.copy("Licenses")]),
        .testTarget(name: "MusicWorkbenchRuntimeTests", dependencies: ["MusicWorkbenchRuntime"], path: "Tests")], swiftLanguageModes: [.v5])
