// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FanProbe",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FanLink", swiftSettings: [.define("FAN_HELPER")]),
        .executableTarget(name: "FanWatch"),
        .executableTarget(name: "FanProbe", dependencies: ["FanLink"]),
        .testTarget(name: "FanProbeTests", dependencies: ["FanProbe", "FanWatch", "FanLink"]),
    ]
)
