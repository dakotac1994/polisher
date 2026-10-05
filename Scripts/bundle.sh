#!/bin/bash
# Build Polisher.app (ad-hoc signed) from the Swift package.
# Personal tool: no Developer ID / notarization — first launch needs
# right-click > Open, and Accessibility permission granted manually.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Polisher"
APP_DIR="build/${APP_NAME}.app"
BIN_DIR="${APP_DIR}/Contents/MacOS"

swift build -c release

rm -rf "${APP_DIR}"
mkdir -p "${BIN_DIR}" "${APP_DIR}/Contents/Resources"
cp ".build/release/${APP_NAME}" "${BIN_DIR}/${APP_NAME}"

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
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>5</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "${APP_DIR}"
echo "Built: ${APP_DIR}"

# Zip for CI artifact / easy transport to the Mac.
ditto -c -k --keepParent "${APP_DIR}" "build/${APP_NAME}.app.zip"
echo "Zipped: build/${APP_NAME}.app.zip"
