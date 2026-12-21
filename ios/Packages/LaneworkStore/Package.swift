// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaneworkStore",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "LaneworkStore", targets: ["LaneworkStore"])
    ],
    dependencies: [
        .package(path: "../LaneworkProtocol")
    ],
    targets: [
        .target(name: "LaneworkStore", dependencies: ["LaneworkProtocol"]),
        .testTarget(name: "LaneworkStoreTests", dependencies: ["LaneworkStore"]),
    ]
)
