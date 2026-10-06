#!/usr/bin/env bash
# Rebuild Polisher, relaunch it, and verify the Oxford-comma per-app
# instruction end to end in TextEdit.
#
# Run on the Mac:  ./Tools/verify-oxford.sh
# The script pauses once for the manual Accessibility re-grant
# (System Settings → Privacy & Security → Accessibility → + →
#  build/Polisher.app → ON), which cannot be scripted.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "=== 1. pull + build ==="
git fetch origin && git reset --hard origin/main
swift build -c release && ./Scripts/bundle.sh

echo "=== 2. relaunch Polisher ==="
pkill -x Polisher 2>/dev/null || true
sleep 1
open build/Polisher.app
sleep 2

echo
echo "=== MANUAL STEP ==="
echo "Re-grant Accessibility: System Settings → Privacy & Security →"
echo "Accessibility → + → select build/Polisher.app → Open → toggle ON."
echo "(Skip if you did not rebuild the binary since the last grant.)"
read -r -p "Press Enter when done… "

echo "=== 3. set per-app instruction ==="
defaults write com.aaroncross.polisher perAppInstructions -dict-add com.apple.TextEdit "Always use Oxford commas."

echo "=== 4. Oxford test in TextEdit (takes ~15s) ==="
SENTENCE="I bought apples, bananas and cherries."
EXPECTED="I bought apples, bananas, and cherries."
RESULT=$(osascript \
  -e 'tell application "TextEdit" to activate' \
  -e 'delay 0.5' \
  -e 'tell application "System Events" to keystroke "n" using command down' \
  -e 'delay 0.8' \
  -e "tell application \"System Events\" to keystroke \"$SENTENCE\"" \
  -e 'delay 0.5' \
  -e 'tell application "System Events" to keystroke "a" using command down' \
  -e 'delay 0.5' \
  -e 'tell application "System Events" to key code 3 using {command down, shift down}' \
  -e 'delay 15' \
  -e 'tell application "TextEdit" to get text of document 1' 2>&1 || true)
TRIMMED=$(printf '%s' "$RESULT" | tr '\n' ' ' | sed -e 's/[[:space:]]*$//')

echo "--- resulting text ---"
echo "$TRIMMED"
echo "----------------------"
if [ "$TRIMMED" = "$EXPECTED" ]; then
  echo "PASS: Oxford comma applied."
  STATUS=0
else
  echo "FAIL: expected [$EXPECTED]"
  STATUS=1
fi

echo "=== 5. cleanup test instruction ==="
defaults delete com.aaroncross.polisher perAppInstructions 2>/dev/null || true
exit "$STATUS"
