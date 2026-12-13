// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhotoSignal",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PhotoSignalCore", targets: ["PhotoSignalCore"]),
        .executable(name: "PhotoSignal", targets: ["Viewer"]),
        .executable(name: "PhotoSignalIndexer", targets: ["Indexer"])
    ],
    targets: [
        .target(name: "PhotoSignalCore", path: "Core"),
        // Keep the original windows working while replacing them incrementally.
        .target(name: "LegacyUI", dependencies: ["PhotoSignalCore"], path: "Sources",
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Viewer", dependencies: ["LegacyUI"], path: "Viewer"),
        .executableTarget(name: "Indexer", dependencies: ["LegacyUI"], path: "Agent"),
        .executableTarget(name: "CoreChecks", dependencies: ["PhotoSignalCore", "LegacyUI"], path: "tests/swift")
    ]
)
