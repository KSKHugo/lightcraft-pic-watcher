// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LightCraftPicWatcher",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LightCraftPicWatcher", targets: ["LightCraftPicWatcher"]),
        // Exposed so the core can be built and tested on its own (`swift test`).
        .library(name: "WatcherCore", targets: ["WatcherCore"])
    ],
    // One third-party dependency: Sparkle, for updates (the app's only network access; it checks
    // GitHub for a new version and verifies every download with an EdDSA signature).
    // Photos never leave the Mac.
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")
    ],
    targets: [
        // Everything without a UI: recognising images, the filters, the verified copy,
        // duplicates, the watch loop and reading LightCraft's settings.
        // Declarations use the `package` access level.
        .target(
            name: "WatcherCore",
            path: "Sources/WatcherCore"
        ),
        // The menu bar app (AppKit status item, SwiftUI views, Sparkle for updates).
        .executableTarget(
            name: "LightCraftPicWatcher",
            dependencies: ["WatcherCore", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/LightCraftPicWatcher",
            // Sparkle.framework is put into Contents/Frameworks by Scripts/build_app.sh.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(
            name: "WatcherCoreTests",
            dependencies: ["WatcherCore"],
            path: "Tests/WatcherCoreTests"
        )
    ]
)
