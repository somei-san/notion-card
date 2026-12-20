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
        .library(name: "NoteStore", targets: ["NoteStore"]),
    ],
    targets: [
        .target(
            name: "NotionKit",
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .target(
            name: "NoteStore",
            dependencies: ["NotionKit"],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "NoteStoreTests",
            dependencies: ["NoteStore", "NotionKit"]
        ),
        .testTarget(
            name: "NotionKitTests",
            dependencies: ["NotionKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
