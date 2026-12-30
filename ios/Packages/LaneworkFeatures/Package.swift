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
        // MIT. Renders the assistant's markdown. Pinned exactly; only this package uses it.
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", exact: "2.4.1"),
    ],
    targets: [
        .target(
            name: "LaneworkFeatures",
            dependencies: [
                "LaneworkProtocol", "LaneworkTransport", "LaneworkPairing",
                "LaneworkStore", "LaneworkDesign",
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
            ]),
        .testTarget(
            name: "LaneworkFeaturesTests",
            dependencies: [
                "LaneworkFeatures",
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
            ]),
    ]
)
