// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LabSuperRuntime",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "LabSuperRuntime", targets: ["LabSuperRuntime"])],
    targets: [.target(name: "LabSuperRuntime", resources: [
        .copy("SupertonicPack.json"), .copy("FluidAudio-LICENSE.txt")
    ])],
    swiftLanguageModes: [.v5]
)
