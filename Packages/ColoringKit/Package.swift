// swift-tools-version: 6.0
import PackageDescription

// ColoringKit is the platform-independent heart of Splotch: SVG line art parsing,
// fillable-region detection, the brush engine, undo, page generators and storage.
// It depends only on Foundation / CoreGraphics / CoreText / ImageIO, so it builds and
// tests on macOS with nothing but the Xcode Command Line Tools.
let package = Package(
    name: "ColoringKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ColoringKit", targets: ["ColoringKit"]),
        .executable(name: "pagetool", targets: ["pagetool"]),
    ],
    targets: [
        .target(name: "ColoringKit"),
        .executableTarget(name: "pagetool", dependencies: ["ColoringKit"]),
        .testTarget(name: "ColoringKitTests", dependencies: ["ColoringKit"]),
    ]
)
