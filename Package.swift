// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tide",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v15),
        .iOS(.v17)
    ],
    products: [
        .library(name: "TideModels", targets: ["TideModels"]),
        .library(name: "TideCore", targets: ["TideCore"]),
        .executable(name: "tide-cli", targets: ["TideCLI"]),
        .executable(name: "Tide", targets: ["TideApp"])
    ],
    targets: [
        .target(
            name: "TideModels",
            path: "Sources/TideModels"
        ),
        .target(
            name: "TideCore",
            dependencies: ["TideModels"],
            path: "Sources/TideCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "TideCLI",
            dependencies: ["TideCore"],
            path: "Sources/TideCLI"
        ),
        .executableTarget(
            name: "TideApp",
            dependencies: ["TideCore"],
            path: "Sources/TideApp",
            resources: [
                .copy("Resources/ProviderIcons"),
                .copy("Resources/MenuBarIcon")
            ]
        ),
        .testTarget(
            name: "TideCoreTests",
            dependencies: ["TideCore"],
            path: "Tests/TideCoreTests"
        )
    ]
)
