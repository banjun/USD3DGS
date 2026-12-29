// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "USD3DGS",
    platforms: [.visionOS(.v27), .macOS(.v27), .iOS(.v27)],
    products: [
        .library(name: "USD3DGS", targets: ["USD3DGS"]),
        .library(name: "Compatible3DGSRenderer", targets: ["Compatible3DGSRenderer"]),
        .library(name: "PointCloudRenderer", targets: ["PointCloudRenderer"]),
    ],
    dependencies: [
        .package(url: "https://github.com/schwa/MetalCompilerPlugin", .upToNextMajor(from: "0.1.5")),
        .package(url: "https://github.com/banjun/MetalRenderTarget", branch: "separate-rendering-system"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "USD3DGS",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
        .target(
            name: "Compatible3DGSRenderer",
            dependencies: [
                .target(name: "USD3DGS"),
                .product(name: "MetalRenderTarget", package: "MetalRenderTarget")
            ],
            exclude: ["Compatible3DGSRenderer.metal"], // by MetalCompilerPlugin
            plugins: [
                .plugin(name: "MetalCompilerPlugin", package: "MetalCompilerPlugin"),
            ],
        ),
        .target(
            name: "PointCloudRenderer",
            dependencies: [
                .target(name: "USD3DGS"),
                .product(name: "MetalRenderTarget", package: "MetalRenderTarget")
            ],
            exclude: ["PointCloudRenderer.metal"], // by MetalCompilerPlugin
            plugins: [
                .plugin(name: "MetalCompilerPlugin", package: "MetalCompilerPlugin"),
            ],
        ),
    ]
)
