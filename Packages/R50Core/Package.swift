// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "R50Core",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "R50Core", targets: ["R50Core"])
    ],
    targets: [
        .target(
            name: "R50Core",
            path: "Sources/R50Core"
        ),
        .testTarget(
            name: "R50CoreTests",
            dependencies: ["R50Core"],
            path: "Tests/R50CoreTests"
        )
    ]
)
