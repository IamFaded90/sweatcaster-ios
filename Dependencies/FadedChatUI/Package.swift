// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "FadedChatUI", platforms: [.iOS(.v18)],
    products: [.library(name: "FadedChatUI", targets: ["FadedChatUI"])],
    dependencies: [.package(url: "https://github.com/gonzalezreal/textual", exact: "0.5.0")],
    targets: [.target(name: "FadedChatUI", dependencies: [.product(name: "Textual", package: "textual")], resources: [.copy("Licenses")]),
              .testTarget(name: "FadedChatUITests", dependencies: ["FadedChatUI"])],
    swiftLanguageModes: [.v5])
