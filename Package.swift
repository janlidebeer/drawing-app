// swift-tools-version:5.9
// Language mode is Swift 5 on purpose. architecture.md says Swift 6; strict concurrency checking
// would make an uncompiled first slice harder to get building. Move to .swiftLanguageVersions([.v6])
// once the slice builds and runs on a Mac.
import PackageDescription

let package = Package(
    name: "DrawingApp",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DrawingApp", targets: ["DrawingApp"]),
    ],
    targets: [
        // Pure logic. No UI, no Metal. These build and test anywhere Swift runs.
        .target(name: "InputKit"),
        .target(name: "CanvasKit"),
        .target(name: "BrushKit", dependencies: ["CanvasKit", "InputKit"]),
        .target(name: "DocumentKit", dependencies: ["CanvasKit"]),

        // The Mac app: AppKit windows, Metal canvas, menus.
        .executableTarget(
            name: "DrawingApp",
            dependencies: ["InputKit", "CanvasKit", "BrushKit", "DocumentKit"]
        ),

        .testTarget(name: "InputKitTests", dependencies: ["InputKit"]),
        .testTarget(name: "CanvasKitTests", dependencies: ["CanvasKit"]),
        .testTarget(name: "BrushKitTests", dependencies: ["BrushKit", "CanvasKit", "InputKit"]),
        .testTarget(name: "DocumentKitTests", dependencies: ["DocumentKit", "CanvasKit"]),
        // The app's own document logic (layers, undo, saving), tested without opening a window.
        .testTarget(name: "DrawingAppTests", dependencies: ["DrawingApp", "BrushKit", "CanvasKit", "DocumentKit"]),
    ]
)
