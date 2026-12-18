// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WatchTrackKit",
    platforms: [.iOS(.v26), .watchOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "WatchTrackKit", targets: ["WatchTrackKit"])
    ],
    targets: [
        .target(name: "WatchTrackKit"),
        .testTarget(name: "WatchTrackKitTests", dependencies: ["WatchTrackKit"])
    ]
)
