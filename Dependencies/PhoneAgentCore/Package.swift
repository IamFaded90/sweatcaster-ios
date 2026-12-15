// swift-tools-version: 6.0
import PackageDescription

let package = Package(name: "PhoneAgentCore", platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PhoneAgentCore", targets: ["PhoneAgentCore"]),
               .executable(name: "PhoneAgentEval", targets: ["PhoneAgentEval"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", revision: "18497b68fdbb3a09528d260a0a0e1e7e61c8c53d")],
    targets: [.target(name: "PhoneAgentCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
                      resources: [.copy("DanishExpressions.tsv")]),
              .executableTarget(name: "PhoneAgentEval", dependencies: ["PhoneAgentCore"]),
              .testTarget(name: "PhoneAgentCoreTests", dependencies: ["PhoneAgentCore"])],
    swiftLanguageModes: [.v5])
