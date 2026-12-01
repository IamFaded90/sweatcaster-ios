// swift-tools-version: 5.10
import PackageDescription
import Foundation
let native = FileManager.default.fileExists(atPath: URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().appendingPathComponent("Frameworks/FastWanNative.xcframework").path)
if ProcessInfo.processInfo.environment["FADEDAI_REQUIRE_FASTWAN_NATIVE"] == "1" && !native {
    fatalError("Run tools/prepare_fastwan_native.py before resolving OfflineVideoRuntime.")
}
var targets: [Target] = [
    .target(name: "OfflineVideoRuntime", dependencies: native
        ? [.target(name: "FastWanNative", condition: .when(platforms: [.iOS]))] : []),
    .testTarget(name: "OfflineVideoRuntimeTests", dependencies: ["OfflineVideoRuntime"])
]
if native { targets.append(.binaryTarget(name: "FastWanNative", path: "Frameworks/FastWanNative.xcframework")) }
let package = Package(name: "OfflineVideoRuntime", platforms: [.iOS("18.0"), .macOS(.v14)],
    products: [.library(name: "OfflineVideoRuntime", type: .dynamic, targets: ["OfflineVideoRuntime"])],
    targets: targets, swiftLanguageVersions: [.v5])
