// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "YTData",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "YTData", targets: ["YTData"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "YTData", dependencies: ["Core"]),
        .testTarget(name: "YTDataTests", dependencies: ["YTData"], path: "Tests", resources: [.copy("Fixtures")])
    ]
)
