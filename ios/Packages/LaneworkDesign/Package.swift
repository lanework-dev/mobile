// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaneworkDesign",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "LaneworkDesign", targets: ["LaneworkDesign"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "LaneworkDesign", dependencies: [],
            resources: [.process("Resources")]),
        .testTarget(name: "LaneworkDesignTests", dependencies: ["LaneworkDesign"]),
    ]
)
