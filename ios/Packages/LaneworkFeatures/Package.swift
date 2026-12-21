// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaneworkFeatures",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "LaneworkFeatures", targets: ["LaneworkFeatures"])
    ],
    dependencies: [
        .package(path: "../LaneworkProtocol"),
        .package(path: "../LaneworkTransport"),
        .package(path: "../LaneworkPairing"),
        .package(path: "../LaneworkStore"),
        .package(path: "../LaneworkDesign"),
    ],
    targets: [
        .target(
            name: "LaneworkFeatures",
            dependencies: [
                "LaneworkProtocol", "LaneworkTransport", "LaneworkPairing",
                "LaneworkStore", "LaneworkDesign",
            ]),
        .testTarget(name: "LaneworkFeaturesTests", dependencies: ["LaneworkFeatures"]),
    ]
)
