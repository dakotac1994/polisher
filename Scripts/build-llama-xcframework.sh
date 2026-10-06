#!/bin/bash
# Build the llama.cpp XCFramework for Polisher (M6, one-time).
#
# Clones ggml-org/llama.cpp at a PINNED build tag (shallow) into
# External/llama.cpp, then runs upstream's build-xcframework.sh for macOS
# with our flags. Output: Frameworks/llama.xcframework (gitignored),
# consumed by SwiftPM as a .binaryTarget — SwiftPM never builds llama.cpp
# itself, so incremental app builds cost nothing extra.
#
# Re-run only to bump the llama.cpp pin (LLAMA_TAG=... ./Scripts/build-llama-xcframework.sh).
#
# Prerequisites (Mac):
#   - Full Xcode.app (the build uses the Xcode CMake generator; CLT alone is not enough)
#   - cmake: brew install cmake
#   - git
set -euo pipefail
cd "$(dirname "$0")/.."

LLAMA_TAG="${LLAMA_TAG:-b11445}"   # pinned — bump deliberately, never float
SRC_DIR="External/llama.cpp"
OUT_DIR="Frameworks/llama.xcframework"

if ! xcode-select -p 2>/dev/null | grep -q "Xcode.app"; then
    echo "error: full Xcode.app is required (xcode-select points at Command Line Tools only)." >&2
    echo "Install Xcode from the App Store, then: sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi
command -v cmake >/dev/null || { echo "error: cmake not found — brew install cmake" >&2; exit 1; }

if [ -d "$OUT_DIR" ] && [ "${FORCE:-0}" != "1" ]; then
    echo "Already built: $OUT_DIR (FORCE=1 to rebuild)"
    exit 0
fi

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
export LLAMA_BUILD_COMMON=ON   # chat-template rendering (common/) — Jinja parity with llama-server
export LLAMA_BUILD_MTMD=OFF    # no vision support — keeps the binary lean
# Script defaults we keep: GGML_METAL=ON, GGML_METAL_EMBED_LIBRARY=ON
# (shaders baked in, nothing to bundle), GGML_BLAS_DEFAULT=ON,
# BUILD_SHARED_LIBS=OFF, server/examples/tests OFF.
(cd "$SRC_DIR" && ./build-xcframework.sh macos)

BUILT="$SRC_DIR/build-apple/llama.xcframework"
if [ ! -d "$BUILT" ]; then
    echo "error: $BUILT not found after build" >&2
    exit 1
fi
mkdir -p Frameworks
rm -rf "$OUT_DIR"
cp -R "$BUILT" "$OUT_DIR"
echo "Built: $OUT_DIR"
du -sh "$OUT_DIR"
