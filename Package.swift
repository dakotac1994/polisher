// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Polisher",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Polisher", targets: ["Polisher"]),
        .library(name: "PolisherCore", targets: ["PolisherCore"]),
    ],
    targets: [
        .target(name: "PolisherCore"),
        .executableTarget(
            name: "Polisher",
            dependencies: ["PolisherCore"]
        ),
        .testTarget(
            name: "PolisherCoreTests",
            dependencies: ["PolisherCore"]
        ),
    ]
)
