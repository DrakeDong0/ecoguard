// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EcoGuard",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "EcoGuard", targets: ["EcoGuard"]),
               .executable(name: "EcoGuardWatchdog", targets: ["EcoGuardWatchdog"])],
    dependencies: [],
    targets: [
        .target(name: "CResource"),
        .target(
            name: "EcoGuardCore",
            dependencies: ["CResource"],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("AppKit")]
        ),
        .executableTarget(
            name: "EcoGuard",
            dependencies: ["EcoGuardCore", "EcoGuardUI"],
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .executableTarget(name: "EcoGuardWatchdog", dependencies: ["CResource"]),
        .target(name: "EcoGuardUI", dependencies: ["EcoGuardCore"], linkerSettings: [.linkedFramework("AppKit")]),
        .testTarget(name: "EcoGuardCoreTests", dependencies: ["EcoGuardCore", "EcoGuardUI", "CResource"])
    ]
)
