// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaneworkTransport",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "LaneworkTransport", targets: ["LaneworkTransport"])
    ],
    dependencies: [
        .package(path: "../LaneworkProtocol"),
        .package(path: "../LaneworkPairing"),
        .package(path: "../LaneworkStore"),
    ],
    targets: [
        .target(
            name: "LaneworkTransport",
            dependencies: ["LaneworkProtocol", "LaneworkPairing", "LaneworkStore"]),
        .testTarget(
            name: "LaneworkTransportTests",
            dependencies: ["LaneworkTransport", "LaneworkProtocol", "LaneworkPairing", "LaneworkStore"]),
    ]
)
