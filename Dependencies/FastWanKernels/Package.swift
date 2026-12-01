// swift-tools-version: 5.10
import PackageDescription

let package = Package(name: "FastWanKernels", platforms: [.iOS("18.0"), .macOS(.v14)],
    products: [.library(name: "FastWanKernels", targets: ["FastWanKernels"])], targets: [
        .target(name: "CFastWan", publicHeadersPath: "include",
                linkerSettings: [.linkedFramework("Accelerate", .when(platforms: [.iOS, .macOS]))]),
        .target(name: "FastWanKernels", dependencies: ["CFastWan"]),
        .testTarget(name: "FastWanKernelsTests", dependencies: ["FastWanKernels"],
                    resources: [.copy("Fixtures")])
    ], cxxLanguageStandard: .cxx17)
