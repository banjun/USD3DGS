// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "USD3DGS",
    platforms: [.visionOS(.v27), .macOS(.v27), .iOS(.v27)],
    products: [.library(name: "USD3DGS", targets: ["USD3DGS"])],
    dependencies: [
        .package(url: "https://github.com/schwa/MetalCompilerPlugin", .upToNextMajor(from: "0.1.5")),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "USD3DGS",
            exclude: [
                "Renderer/PointCloudRenderer/PointCloudRenderer.metal", // by MetalCompilerPlugin
                "Renderer/Compatible3DGSRenderer/Compatible3DGSRenderer.metal", // by MetalCompilerPlugin
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
            plugins: [
                .plugin(name: "MetalCompilerPlugin", package: "MetalCompilerPlugin")
            ],
        ),

    ]
)
