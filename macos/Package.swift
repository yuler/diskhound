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
    dependencies: [
        .package(path: "../shared"),
    ],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
        ),
        .target(
            name: "DiskhoundCore",
            dependencies: [
                .product(name: "DiskhoundSync", package: "shared"),
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "diskhound",
            dependencies: [
                "DiskhoundCore",
                .product(name: "DiskhoundSync", package: "shared"),
            ]
        ),
        .executableTarget(
            name: "DiskhoundApp",
            dependencies: [
                "DiskhoundCore",
                .product(name: "DiskhoundSync", package: "shared"),
                "Sparkle",
            ],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(
            name: "DiskhoundCoreTests",
            dependencies: [
                "DiskhoundCore",
                .product(name: "DiskhoundSync", package: "shared"),
            ]
        ),
    ]
)
