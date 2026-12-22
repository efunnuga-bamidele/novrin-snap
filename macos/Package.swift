// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-snap",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SnapCore", targets: ["SnapCore"])],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        .target(name: "SnapCore", dependencies: [.product(name: "NovrinKit", package: "novrin-kit")]),
        .executableTarget(name: "NovrinSnap", dependencies: [
            "SnapCore", .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit"),
        ]),
        .testTarget(name: "SnapCoreTests", dependencies: ["SnapCore"]),
    ],
    swiftLanguageModes: [.v6]
)
