// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PlayerUI",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PlayerUI", targets: ["PlayerUI"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../DesignSystem")
    ],
    targets: [
        .target(name: "PlayerUI", dependencies: ["Core", "DesignSystem"]),
        .testTarget(name: "PlayerUITests", dependencies: ["PlayerUI"], resources: [.copy("teal.mp4")])
    ]
)
