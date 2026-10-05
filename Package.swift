// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Polisher",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Polisher", targets: ["Polisher"]),
        .executable(name: "PolisherEval", targets: ["PolisherEval"]),
        .library(name: "PolisherCore", targets: ["PolisherCore"]),
    ],
    targets: [
        .target(name: "PolisherCore"),
        .executableTarget(
            name: "Polisher",
            dependencies: ["PolisherCore"]
        ),
        .executableTarget(
            name: "PolisherEval",
            dependencies: ["PolisherCore"]
        ),
        .testTarget(
            name: "PolisherCoreTests",
            dependencies: ["PolisherCore"]
        ),
    ]
)
