#!/bin/bash
# Build Polisher.app from the Swift package.
# Personal tool: no Developer ID / notarization — first launch needs
# right-click > Open, and Accessibility permission granted manually.
#
# SIGNING: a stable self-signed identity is used when one is available, so
# the Accessibility TCC grant SURVIVES a rebuild. An ad-hoc signature
# (`codesign --sign -`) has a cdhash-based designated requirement
# ("cdhash H"..."), and the cdhash changes on every rebuild — so macOS
# treats every build as a different app and the Accessibility grant has to
# be redone by hand each time. A certificate-based requirement
# ("identifier ... and certificate root = H"...") is stable across rebuilds,
# so the grant persists. POLISHER_SIGN_IDENTITY overrides the identity name;
# POLISHER_SIGN_ADHOC=1 forces the old ad-hoc behaviour.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Polisher"
APP_DIR="build/${APP_NAME}.app"
BIN_DIR="${APP_DIR}/Contents/MacOS"

swift build -c release

rm -rf "${APP_DIR}"
mkdir -p "${BIN_DIR}" "${APP_DIR}/Contents/Resources"
cp ".build/release/${APP_NAME}" "${BIN_DIR}/${APP_NAME}"

# M6: embed the llama.cpp framework. The binary links
# @rpath/llama.framework, so it must ship inside the bundle or the
# app dies at dyld launch. SwiftPM stages it at .build/release/.
if [ -d ".build/release/llama.framework" ]; then
    FW_DIR="${APP_DIR}/Contents/Frameworks"
    mkdir -p "${FW_DIR}"
    rm -rf "${FW_DIR}/llama.framework"
    cp -R ".build/release/llama.framework" "${FW_DIR}/"
    install_name_tool -add_rpath "@executable_path/../Frameworks" "${BIN_DIR}/${APP_NAME}"
fi

cat > "${APP_DIR}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Polisher</string>
    <key>CFBundleDisplayName</key><string>Polisher</string>
    <key>CFBundleIdentifier</key><string>com.aaroncross.polisher</string>
    <key>CFBundleExecutable</key><string>Polisher</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.2.0</string>
    <key>CFBundleVersion</key><string>8</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# --- signing -----------------------------------------------------------------
# Prefer a stable certificate identity over ad-hoc, so the Accessibility grant
# survives rebuilds (see the note at the top of this file). Falls back to
# ad-hoc when no such identity is present — that is the case on CI runners
# and on any machine without the "Polisher Dev" certificate.
SIGN_IDENTITY="${POLISHER_SIGN_IDENTITY:-Polisher Dev}"
SIGN_ARGS=()

if [ "${POLISHER_SIGN_ADHOC:-0}" = "1" ]; then
    echo "Signing: ad-hoc (POLISHER_SIGN_ADHOC=1)"
    SIGN_ARGS=(-s -)
else
    # Resolve the identity NAME to its SHA-1 so codesign never has to guess
    # between two same-named identities in different keychains.
    SIGN_SHA=""
    if command -v security >/dev/null 2>&1; then
        # "security find-identity -v -p codesigning" prints one line per VALID
        # identity as:  1) <40-hex SHA-1> "<name>".  Match on the name, then
        # take the SHA-1 out of that line.
        # stdin is closed off and a 15s alarm guards the call so a keychain
        # prompt can never block a CI run; on a runner with no identity this
        # simply prints nothing.
        SIGN_SHA=$(perl -e 'alarm 15; exec @ARGV' \
            security find-identity -v -p codesigning </dev/null 2>/dev/null \
            | grep -F "\"${SIGN_IDENTITY}\"" \
            | head -1 \
            | sed -E 's/^[[:space:]]*[0-9]+\) ([0-9A-Fa-f]{40}).*/\1/' || true)
    fi
    if [ -n "$SIGN_SHA" ]; then
        SIGN_ARGS=(-s "$SIGN_SHA")
        echo "Signing: ${SIGN_IDENTITY} (${SIGN_SHA})"
    else
        echo "Signing: ad-hoc (no '${SIGN_IDENTITY}' identity found in the keychain)"
        SIGN_ARGS=(-s -)
    fi
fi

codesign --force --deep "${SIGN_ARGS[@]}" "${APP_DIR}"
echo "Built: ${APP_DIR}"
echo "Requirement: $(codesign -d -r- "${APP_DIR}" 2>/dev/null | tail -1)"

# Zip for CI artifact / easy transport to the Mac.
ditto -c -k --keepParent "${APP_DIR}" "build/${APP_NAME}.app.zip"
echo "Zipped: build/${APP_NAME}.app.zip"
