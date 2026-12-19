// swift-tools-version: 5.10
import PackageDescription
let package = Package(name: "Breeze", platforms: [.macOS(.v14)], targets: [
    .target(name: "BreezeCore"),
    .executableTarget(name: "BreezeHelper", dependencies: ["BreezeCore"]),
    .executableTarget(name: "Breeze", dependencies: ["BreezeCore"]),
    .testTarget(name: "BreezeCoreTests", dependencies: ["BreezeCore"])
])
