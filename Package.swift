// swift-tools-version:5.10
import Foundation
import PackageDescription

let packagesDir = ProcessInfo.processInfo.environment["DICTATOR_PACKAGES_DIR"] ?? "../../packages"

let package = Package(
    name: "AgentHarness",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HarnessCore", targets: ["HarnessCore"]),
        .executable(name: "agent-harness", targets: ["AgentHarness"]),
        .executable(name: "AgentHarnessApp", targets: ["AgentHarnessApp"]),
        .executable(name: "dictator", targets: ["DictatorTool"])
    ],
    dependencies: [
        .package(name: "ColorPalette", path: "\(packagesDir)/ColorPalette"),
        .package(name: "PlatformServices", path: "\(packagesDir)/PlatformServices"),
        .package(name: "PlatformMac", path: "\(packagesDir)/PlatformMac"),
        .package(name: "TelegramRust", path: "\(packagesDir)/TelegramRust"),
        .package(name: "Loom", path: "\(packagesDir)/Loom"),
        .package(name: "LoomWidgets", path: "\(packagesDir)/LoomWidgets"),
        .package(name: "LoomCompilerXPC", path: "\(packagesDir)/LoomCompilerXPC"),
    ],
    targets: [
        .executableTarget(name: "LoomCompileService", dependencies: [.product(name: "LoomCompilerServer", package: "LoomCompilerXPC")], swiftSettings: [.unsafeFlags(["-Onone"])]),
        .target(
            name: "HarnessObjC"
        ),
        .target(
            name: "LoomWidgetKit",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomWidgets", package: "LoomWidgets"),
                .product(name: "Loom3D", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "IsolatedXPC", package: "PlatformMac"),
            ],
            resources: [.copy("Resources/Examples"), .copy("Resources/loom-widgets.md")]
        ),
        .target(
            name: "HarnessCore",
            dependencies: ["HarnessObjC", "LoomWidgetKit"],
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("Virtualization"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "AgentHarness",
            dependencies: ["HarnessCore"]
        ),
        .target(
            name: "DictatorSetup"
        ),
        .executableTarget(
            name: "DictatorTool",
            dependencies: ["DictatorSetup"]
        ),
        .executableTarget(
            name: "AgentHarnessApp",
            dependencies: [
                "HarnessCore",
                "DictatorSetup",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "ColorPalette", package: "ColorPalette"),
                .product(name: "PlatformColorMac", package: "PlatformMac"),
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "TelegramRust", package: "TelegramRust")
            ],
            resources: [.process("Resources"), .copy("LoomScreens")]
        ),
        .testTarget(
            name: "HarnessCoreTests",
            dependencies: ["HarnessCore", "DictatorSetup", "LoomWidgetKit", .product(name: "LoomCompilerServer", package: "LoomCompilerXPC"), .product(name: "IsolatedXPC", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")]
        ),
        .testTarget(
            name: "AgentHarnessAppTests",
            dependencies: [
                "AgentHarnessApp",
                "HarnessCore",
                "DictatorSetup",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices")
            ]
        )
    ]
)
