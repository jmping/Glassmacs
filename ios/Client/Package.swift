// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GlassmacsMobileCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "GlassmacsMobileCore", targets: ["GlassmacsMobileCore"])],
    targets: [
        .target(name: "GlassmacsMobileCore"),
        .testTarget(name: "GlassmacsMobileCoreTests", dependencies: ["GlassmacsMobileCore"])
    ]
)
