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
        // M6: prebuilt llama.cpp (Metal). Built once via
        // Scripts/build-llama-xcframework.sh — run it before swift build.
        .binaryTarget(name: "llama", path: "Frameworks/llama.xcframework"),
        .target(name: "LlamaCore", dependencies: ["llama"]),
        .executableTarget(name: "LlamaSmoke", dependencies: ["LlamaCore", "PolisherCore"]),
        .executableTarget(
            name: "Polisher",
            dependencies: ["PolisherCore", "LlamaCore"]
        ),
        .executableTarget(
            name: "PolisherEval",
            dependencies: ["PolisherCore", "LlamaCore"]
        ),
        .testTarget(
            name: "PolisherCoreTests",
            dependencies: ["PolisherCore"]
        ),
    ]
)
