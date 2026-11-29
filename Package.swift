// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PriceIsland",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "PriceIsland"),
        .testTarget(name: "PriceIslandTests", dependencies: ["PriceIsland"])
    ]
)
