#!/bin/bash
# Build llama.cpp as a static XCFramework for SwiftPM linking (M6).
#
# llama.cpp is CMake-only (no Xcode project, no Package.swift), so we
# prebuild once here and SwiftPM links the binary via .binaryTarget.
# SwiftPM never touches CMake.
#
# Output: Vendor/llama.xcframework (macos-arm64 slice, Headers/ for C interop)
# Usage: ./Tools/build-xcframework.sh [--clean]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$REPO_ROOT/Vendor"
SRC="$VENDOR/llama.cpp-src"
BUILD="$VENDOR/llama.cpp-build"
XCF="$VENDOR/llama.xcframework"
# llama.cpp moves fast; Gemma 4 arch support needs a recent tree
# (b7754 predates it: "unknown model architecture: 'gemma4'").
# Tracks master HEAD shallow; the exact SHA is printed at build time
# for traceability. Pin to a tag only when one is known-good.
# Usage: ./Tools/build-xcframework.sh [--clean] [ref]
LLAMA_REF="${2:-master}"

if [[ "${1:-}" == "--clean" ]]; then
    rm -rf "$SRC" "$BUILD" "$XCF"
fi

mkdir -p "$VENDOR"

if [[ ! -d "$SRC/.git" ]]; then
    echo "==> Cloning llama.cpp @ $LLAMA_REF ..."
    git clone --depth 1 --branch "$LLAMA_REF" \
        https://github.com/ggerganov/llama.cpp.git "$SRC"
else
    echo "==> Updating llama.cpp source to $LLAMA_REF ..."
    git -C "$SRC" fetch --depth 1 origin "$LLAMA_REF" || true
    git -C "$SRC" checkout -q FETCH_HEAD || git -C "$SRC" checkout -q "$LLAMA_REF"
fi
echo "==> llama.cpp SHA: $(git -C "$SRC" rev-parse --short HEAD)"

echo "==> CMake configure (static, Metal on, no server/tools) ..."
cmake -S "$SRC" -B "$BUILD" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DLLAMA_BUILD_TESTS=OFF \
    -DLLAMA_BUILD_EXAMPLES=OFF \
    -DLLAMA_BUILD_COMMON=ON \
    -DGGML_METAL=ON \
    -DGGML_OPENMP=OFF \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0

echo "==> Building (this takes a few minutes) ..."
cmake --build "$BUILD" --config Release -j "$(sysctl -n hw.ncpu)"

echo "==> Merging static libs ..."
find "$BUILD" -name "lib*.a" | sort
COMBINED="$BUILD/libllama_combined.a"
# shellcheck disable=SC2207
LIBS=($(find "$BUILD" -name "libllama.a" -o -name "libcommon.a" -o -name "libggml*.a" | sort))
libtool -static -o "$COMBINED" "${LIBS[@]}"

echo "==> Packaging $XCF ..."
rm -rf "$XCF"
mkdir -p "$XCF/macos-arm64/Headers"
cp "$COMBINED" "$XCF/macos-arm64/libllama.a"
# Public C API headers for the LlamaBridge shim.
cp "$SRC/include/llama.h" "$XCF/macos-arm64/Headers/"
cp "$SRC/common/common.h" "$XCF/macos-arm64/Headers/" 2>/dev/null || true
cp "$SRC/common/sampling.h" "$XCF/macos-arm64/Headers/" 2>/dev/null || true

cat > "$XCF/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>AvailableLibraries</key>
    <array>
        <dict>
            <key>BinaryPath</key>
            <string>libllama.a</string>
            <key>HeadersPath</key>
            <string>Headers</string>
            <key>LibraryIdentifier</key>
            <string>macos-arm64</string>
            <key>LibraryPath</key>
            <string>libllama.a</string>
            <key>SupportedArchitectures</key>
            <array>
                <string>arm64</string>
            </array>
            <key>SupportedPlatform</key>
            <string>macos</string>
        </dict>
    </array>
    <key>CFBundlePackageType</key>
    <string>XFWK</string>
    <key>XCFrameworkFormatVersion</key>
    <string>1.0</string>
</dict>
</plist>
PLIST

echo "==> Syncing C headers for the LlamaBridge target ..."
BRIDGE_PRIVATE="$REPO_ROOT/Sources/LlamaBridge/private"
mkdir -p "$BRIDGE_PRIVATE"
cp "$SRC/include/llama.h" "$BRIDGE_PRIVATE/"
cp "$SRC/ggml/include/ggml.h" "$SRC/ggml/include/ggml-"*.h "$SRC/ggml/include/gguf.h" "$BRIDGE_PRIVATE/"

echo "==> Done: $XCF"
ls -lh "$XCF/macos-arm64/"
