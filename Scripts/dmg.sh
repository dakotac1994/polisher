#!/usr/bin/env bash
# Build a distributable Polisher.dmg from build/Polisher.app.
# Run on a Mac after ./Scripts/bundle.sh. Best-effort (not CI-tested):
# hdiutil layout follows the usual drag-to-Applications pattern.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Polisher.app"
DMG="build/Polisher.dmg"
VOLNAME="Polisher"

[ -d "$APP" ] || { echo "missing $APP — run ./Scripts/bundle.sh first"; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "$VOLNAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
echo "wrote $DMG"
