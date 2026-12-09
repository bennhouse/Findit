// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Scova",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ScovaCore", targets: ["ScovaCore"]),
        .executable(name: "scova", targets: ["scova"]),
        .executable(name: "ScovaApp", targets: ["ScovaApp"]),
    ],
    targets: [
        // Search engine: sites, query variants, relevance filter. No UI.
        .target(name: "ScovaCore", path: "Sources/ScovaCore"),
        // Command-line front end used to test the engine on real searches.
        .executableTarget(name: "scova", dependencies: ["ScovaCore"], path: "Sources/scova"),
        // The macOS app. Built as "ScovaApp" (the CLI is "scova" and macOS file names ignore case),
        // copied into Scova.app/Contents/MacOS/Scova by scripts/build-app.sh.
        .executableTarget(name: "ScovaApp", dependencies: ["ScovaCore"], path: "Sources/ScovaApp"),
    ],
    swiftLanguageModes: [.v5]
)
