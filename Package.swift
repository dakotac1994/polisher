// swift-tools-version:5.9
import PackageDescription
import Foundation

// M6: prebuilt llama.cpp (Metal), pinned to tag b11445.
//
// SwiftPM fetches the artifact itself (URL + SHA-256 checksum), so:
//   * a fresh clone builds with no setup step — no manual download, no
//     CI-only fetch step that a workflow file would have to carry;
//   * local and CI link the exact same bytes (the prebuilt upstream release
//     asset, built with LLAMA_BUILD_COMMON=OFF — see
//     docs/m6-embedded-llamacpp-plan.md for the chat-template tradeoff).
//
// ESCAPE HATCH: `./Scripts/build-llama-xcframework.sh --from-source` builds
// llama.cpp from source at the pinned tag with LLAMA_BUILD_COMMON=ON (Jinja
// chat-template parity) into Frameworks/llama.xcframework (gitignored).
// Build with POLISHER_LLAMA_LOCAL=1 to link that local build instead of the
// downloaded one.
let llamaTag = "b11445"
let llamaURL =
    "https://github.com/ggml-org/llama.cpp/releases/download/\(llamaTag)/llama-\(llamaTag)-xcframework.zip"
let llamaChecksum = "377a5d59e1787b16a272f3d1fe3450e76a065a91fd6fc5c336c3ce988af94ef3"
let useLocalLlama = ProcessInfo.processInfo.environment["POLISHER_LLAMA_LOCAL"] == "1"

let llamaTarget: Target = useLocalLlama
    ? .binaryTarget(name: "llama", path: "Frameworks/llama.xcframework")
    : .binaryTarget(name: "llama", url: llamaURL, checksum: llamaChecksum)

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
        // M6: prebuilt llama.cpp (Metal) — see the notes at the top.
        llamaTarget,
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
