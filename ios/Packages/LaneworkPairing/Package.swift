// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaneworkPairing",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "LaneworkPairing", targets: ["LaneworkPairing"])
    ],
    dependencies: [
        .package(path: "../LaneworkProtocol")
    ],
    targets: [
        .target(name: "LaneworkPairing", dependencies: ["LaneworkProtocol"]),
        .testTarget(
            name: "LaneworkPairingTests", dependencies: ["LaneworkPairing", "LaneworkProtocol"],
            resources: [.copy("Fixtures")]),
    ]
)
