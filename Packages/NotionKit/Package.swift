// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "NotionKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "NotionKit", targets: ["NotionKit"]),
    ],
    targets: [
        .target(
            name: "NotionKit",
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "NotionKitTests",
            dependencies: ["NotionKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
