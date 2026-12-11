// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HeadroomKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HeadroomKit", targets: ["HeadroomKit"]),
    ],
    targets: [
        .target(
            name: "HeadroomKit",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .testTarget(
            name: "HeadroomKitTests",
            dependencies: ["HeadroomKit"]
        ),
    ]
)
