// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Recodile",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "RecodileCore", targets: ["RecodileCore"]),
        .executable(name: "Recodile", targets: ["Recodile"])
    ],
    targets: [
        .target(name: "RecodileCore"),
        .executableTarget(name: "Recodile", dependencies: ["RecodileCore"]),
        .testTarget(name: "RecodileCoreTests", dependencies: ["RecodileCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "RecodileCaptureTests", dependencies: ["Recodile"])
    ],
    swiftLanguageModes: [.v5]
)
