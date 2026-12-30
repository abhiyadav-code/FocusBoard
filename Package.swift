// swift-tools-version: 5.9
//
//  Package.swift
//  FocusBoard
//
//  Tests and pictures without Xcode, over the same sources as the Xcode project.
//

import PackageDescription

let package = Package(
    name: "FocusBoard",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FocusBoardKit", targets: ["FocusBoardKit"]),
        .library(name: "FocusBoardViews", targets: ["FocusBoardViews"]),
        .executable(name: "render-harness", targets: ["RenderHarness"]),
    ],
    targets: [
        .target(
            name: "FocusBoardKit",
            path: "FocusBoardKit",
            resources: [.copy("Fixtures/sample-board.json")]
        ),
        .target(
            name: "FocusBoardViews",
            dependencies: ["FocusBoardKit"],
            path: "FocusBoardViews"
        ),
        .executableTarget(
            name: "RenderHarness",
            dependencies: ["FocusBoardKit", "FocusBoardViews"],
            path: "Tools/RenderHarness"
        ),
        .testTarget(
            name: "FocusBoardKitTests",
            dependencies: ["FocusBoardKit"],
            path: "Tests/FocusBoardKitTests"
        ),
    ]
)
