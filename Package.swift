// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "VPSBar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MonitorKit"),
        .executableTarget(name: "VPSBar", dependencies: ["MonitorKit"]),
        .testTarget(name: "MonitorKitTests", dependencies: ["MonitorKit"]),
    ]
)
