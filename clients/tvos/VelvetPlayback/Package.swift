// swift-tools-version: 6.1
import PackageDescription

// XcodeGen cannot specify dependency traits. Keep the engine pin and its
// optional decoder together so regeneration preserves the playback routes.
let package = Package(
    name: "VelvetPlayback",
    platforms: [.tvOS("17.4")],
    products: [.library(name: "VelvetPlayback", targets: ["VelvetPlayback"])],
    dependencies: [
        .package(
            url: "https://github.com/superuser404notfound/AetherEngine",
            exact: "7.82.0",
            traits: ["DualLayerDolbyVision"]
        )
    ],
    targets: [
        .target(
            name: "VelvetPlayback",
            dependencies: [.product(name: "AetherEngine", package: "AetherEngine")]
        )
    ]
)
