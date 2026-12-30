// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaneworkProtocol",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "LaneworkProtocol", targets: ["LaneworkProtocol"])
    ],
    dependencies: [],
    targets: [
        .target(name: "LaneworkProtocol", dependencies: []),
        .testTarget(
            name: "LaneworkProtocolTests", dependencies: ["LaneworkProtocol"],
            resources: [.copy("Fixtures")]),
    ]
)
