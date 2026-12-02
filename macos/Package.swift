// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GlassmacsLauncher",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "GlassmacsLauncherCore", targets: ["GlassmacsLauncherCore"]),
        .executable(name: "GlassmacsLauncher", targets: ["GlassmacsLauncher"]),
        .executable(name: "GlassmacsQuitAlert", targets: ["GlassmacsQuitAlert"]),
        .executable(name: "GlassmacsShare", targets: ["GlassmacsShare"]),
        .executable(name: "GlassmacsPrint", targets: ["GlassmacsPrint"])
    ],
    targets: [
        .target(name: "GlassmacsLauncherCore"),
        .executableTarget(
            name: "GlassmacsLauncher",
            dependencies: ["GlassmacsLauncherCore"]
        ),
        .executableTarget(name: "GlassmacsQuitAlert"),
        .executableTarget(name: "GlassmacsShare"),
        .executableTarget(name: "GlassmacsPrint"),
        .testTarget(
            name: "GlassmacsLauncherCoreTests",
            dependencies: ["GlassmacsLauncherCore"]
        )
    ]
)
