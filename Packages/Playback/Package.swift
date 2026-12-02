// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Playback",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Playback", targets: ["Playback"])],
    dependencies: [
        .package(path: "../Core"),
        .package(url: "https://github.com/alexeichhorn/YouTubeKit.git", exact: "0.4.10")
    ],
    targets: [
        .target(name: "Playback", dependencies: ["Core", "YouTubeKit"]),
        .testTarget(name: "PlaybackTests", dependencies: ["Playback"], resources: [.copy("Fixtures")])
    ]
)
