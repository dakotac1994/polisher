#!/bin/bash
# Fetch (or build) the llama.cpp XCFramework for Polisher (M6).
#
# NO SETUP STEP NEEDED ANY MORE: Package.swift declares the prebuilt as a
# REMOTE .binaryTarget (URL + SHA-256), so SwiftPM downloads and verifies the
# artifact itself on a fresh clone — locally and in CI, with identical bytes.
# This script is kept for two things:
#
#   * --from-source (the escape hatch): clone ggml-org/llama.cpp at the
#     pinned tag (shallow) and run upstream's build-xcframework.sh macos with
#     our flags. Needs full Xcode.app (the Xcode CMake generator; CLT alone
#     fails) + cmake. Enables LLAMA_BUILD_COMMON=ON (Jinja chat templates)
#     and disables mtmd. Build with POLISHER_LLAMA_LOCAL=1 to link it.
#   * the default download path, for an offline/air-gapped machine or to
#     produce a local copy: it downloads upstream's prebuilt XCFramework for
#     the pinned tag. No Xcode, no cmake — just curl + unzip (~30s, 62MB).
#     It's built with Metal on and the shaders embedded. Note: the prebuilt
#     is made with LLAMA_BUILD_COMMON=OFF, so it does NOT include common/
#     chat-template rendering — see docs/m6-embedded-llamacpp-plan.md for how
#     phase 3 handles chat formatting without it. The bytes are identical to
#     the artifact SwiftPM downloads.
#
# Output (either path): Frameworks/llama.xcframework (gitignored).
# SwiftPM never builds llama.cpp itself, so incremental app builds cost
# nothing extra.
# Re-run with FORCE=1 to re-fetch/rebuild, or LLAMA_TAG=... to bump the pin.
set -euo pipefail
cd "$(dirname "$0")/.."

LLAMA_TAG="${LLAMA_TAG:-b11445}"   # pinned — bump deliberately, never float
OUT_DIR="Frameworks/llama.xcframework"

if [ -d "$OUT_DIR" ] && [ "${FORCE:-0}" != "1" ]; then
    echo "Already present: $OUT_DIR (FORCE=1 to re-fetch/rebuild)"
    exit 0
fi

if [ "${1:-}" = "--from-source" ]; then
    SRC_DIR="External/llama.cpp"
    if ! xcode-select -p 2>/dev/null | grep -q "Xcode.app"; then
        echo "error: full Xcode.app is required (xcode-select points at Command Line Tools only)." >&2
        echo "Install Xcode from the App Store, then: sudo xcode-select -s /Applications/Xcode.app" >&2
        exit 1
    fi
    command -v cmake >/dev/null || { echo "error: cmake not found — brew install cmake" >&2; exit 1; }

    if [ ! -d "$SRC_DIR/.git" ]; then
        echo "Cloning llama.cpp @ $LLAMA_TAG (shallow)…"
        rm -rf "$SRC_DIR"
        mkdir -p External
        git clone --depth 1 --branch "$LLAMA_TAG" https://github.com/ggml-org/llama.cpp.git "$SRC_DIR"
    else
        echo "Using existing $SRC_DIR @ $LLAMA_TAG"
        git -C "$SRC_DIR" fetch --depth 1 origin tag "$LLAMA_TAG" 2>/dev/null || true
        git -C "$SRC_DIR" checkout -q FETCH_HEAD 2>/dev/null || true
    fi

    echo "Building XCFramework (macOS, ~1–3 min)…"
    export LLAMA_BUILD_COMMON=ON   # chat-template rendering (common/) — Jinja parity
    export LLAMA_BUILD_MTMD=OFF    # no vision support — keeps the binary lean
    # Script defaults we keep: GGML_METAL=ON, GGML_METAL_EMBED_LIBRARY=ON
    # (shaders baked in, nothing to bundle), GGML_BLAS_DEFAULT=ON,
    # BUILD_SHARED_LIBS=OFF, server/examples/tests OFF.
    (cd "$SRC_DIR" && ./build-xcframework.sh macos)

    BUILT="$SRC_DIR/build-apple/llama.xcframework"
    [ -d "$BUILT" ] || { echo "error: $BUILT not found after build" >&2; exit 1; }
    mkdir -p Frameworks
    rm -rf "$OUT_DIR"
    cp -R "$BUILT" "$OUT_DIR"
else
    URL="https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_TAG}/llama-${LLAMA_TAG}-xcframework.zip"
    echo "Downloading prebuilt llama.cpp XCFramework @ $LLAMA_TAG …"
    mkdir -p Frameworks
    rm -rf "$OUT_DIR"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    curl -fL --progress-bar -o "$tmp/llama.zip" "$URL"
    unzip -q "$tmp/llama.zip" -d "$tmp"
    FW="$(find "$tmp" -maxdepth 3 -name "llama.xcframework" -type d | head -1)"
    [ -n "$FW" ] || { echo "error: llama.xcframework not found in zip" >&2; exit 1; }
    cp -R "$FW" "$OUT_DIR"
fi

echo "Ready: $OUT_DIR"
du -sh "$OUT_DIR"
