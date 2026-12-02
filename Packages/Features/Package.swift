// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Features",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Features", targets: ["Features"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../DesignSystem")
    ],
    targets: [
        .target(name: "Features", dependencies: ["Core", "DesignSystem"]),
        .testTarget(name: "FeaturesTests", dependencies: ["Features", "Core", "DesignSystem"])
    ]
)
