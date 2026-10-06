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
        // M6: prebuilt llama.cpp static lib (Tools/build-xcframework.sh).
        // llama.cpp is CMake-only; SwiftPM links the binary, never CMake.
        .binaryTarget(name: "llama", path: "Vendor/llama.xcframework"),
        .target(
            name: "LlamaBridge",
            dependencies: ["llama"],
            publicHeadersPath: "include",
            // llama.h + ggml headers live in private/ (module map would
            // choke on backend/C++-only headers if they were public).
            cSettings: [.headerSearchPath("private")],
            // Static libllama.a needs Metal (ggml-metal), Accelerate
            // (cblas) and libc++ (sampler/unicode are C++).
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("Accelerate"),
                .linkedLibrary("c++"),
            ]
        ),
        .target(name: "PolisherCore", dependencies: ["LlamaBridge"]),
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
