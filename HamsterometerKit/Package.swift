// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HamsterometerKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HamsterometerKit", targets: ["HamsterometerKit"]),
    ],
    targets: [
        .target(
            name: "HamsterometerKit",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .testTarget(
            name: "HamsterometerKitTests",
            dependencies: ["HamsterometerKit"]
        ),
    ]
)
