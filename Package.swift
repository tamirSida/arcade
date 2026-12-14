// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Arcade",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ArcadeApp", targets: ["ArcadeApp"]),
        .library(name: "ArcadeKit", targets: ["ArcadeKit"]),
        .library(name: "WispChase", targets: ["WispChase"]),
    ],
    targets: [
        .target(name: "ArcadeKit"),
        .target(name: "WispChase", dependencies: ["ArcadeKit"]),
        .executableTarget(name: "ArcadeApp", dependencies: ["ArcadeKit", "WispChase"]),
        .testTarget(name: "ArcadeKitTests", dependencies: ["ArcadeKit"]),
        .testTarget(name: "WispChaseTests", dependencies: ["WispChase", "ArcadeKit"]),
    ],
    swiftLanguageModes: [.v5]
)
