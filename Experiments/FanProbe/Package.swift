// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FanProbe",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "FanProbe"),
        .testTarget(name: "FanProbeTests", dependencies: ["FanProbe"]),
    ]
)
