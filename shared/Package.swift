// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DiskhoundSync",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "DiskhoundSync",
            targets: ["DiskhoundSync"]
        ),
    ],
    targets: [
        .target(
            name: "DiskhoundSync"
        ),
        .testTarget(
            name: "DiskhoundSyncTests",
            dependencies: ["DiskhoundSync"]
        ),
    ]
)
