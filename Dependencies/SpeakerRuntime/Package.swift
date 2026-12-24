// swift-tools-version: 6.2
import PackageDescription

let package = Package(name: "SpeakerRuntime", platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "FadedAISpeakerRuntime", targets: ["FadedAISpeakerRuntime"])],
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "7c22cc6131a618302283e6c13f92e7d66e432ddc", traits: ["Diarizer", "TTS"])],
    targets: [.target(name: "FadedAISpeakerRuntime", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")], resources: [.copy("VoicePacks.json")])],
    swiftLanguageModes: [.v5])
