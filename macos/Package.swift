// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "diskhound",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DiskhoundCore", targets: ["DiskhoundCore"]),
        .executable(name: "diskhound", targets: ["diskhound"]),
        .executable(name: "DiskhoundApp", targets: ["DiskhoundApp"]),
    ],
    targets: [
        .target(
            name: "DiskhoundCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "diskhound",
            dependencies: ["DiskhoundCore"]
        ),
        .executableTarget(
            name: "DiskhoundApp",
            dependencies: ["DiskhoundCore"]
        ),
        .testTarget(
            name: "DiskhoundCoreTests",
            dependencies: ["DiskhoundCore"]
        ),
    ]
)
