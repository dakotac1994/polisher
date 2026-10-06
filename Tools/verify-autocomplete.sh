#!/usr/bin/env bash
# Rebuild Polisher, relaunch it, and verify M5 autocomplete end to end:
# type a fragment in TextEdit, wait for the ghost, Tab to accept,
# and check the completion landed in the text.
#
# Run on the Mac:  ./Tools/verify-autocomplete.sh
# The script pauses once for the manual Accessibility re-grant
# (System Settings → Privacy & Security → Accessibility → + →
#  build/Polisher.app → ON), which cannot be scripted.
# The terminal running this script also needs Accessibility, or the
# System Events keystrokes won't land.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "=== 1. pull + build ==="
git fetch origin && git reset --hard origin/main
swift build -c release && ./Scripts/bundle.sh

echo "=== 2. enable autocomplete (before launch, so the flag is read at startup) ==="
defaults write com.aaroncross.polisher autocompleteEnabled -bool true

echo "=== 3. launch Polisher ==="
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

echo "=== 4. relaunch so everything initializes WITH Accessibility granted ==="
pkill -x Polisher 2>/dev/null || true
sleep 1
open build/Polisher.app
sleep 2

echo "=== 5. autocomplete test in TextEdit (takes ~10s) ==="
# Engine runs at temperature 0: this prefix deterministically
# completes to "dog." (measured by Tools/measure-complete.py).
FRAGMENT="The quick brown fox jumps over the lazy"
RESULT=$(osascript \
  -e 'tell application "TextEdit" to activate' \
  -e 'delay 0.5' \
  -e 'tell application "System Events" to keystroke "n" using command down' \
  -e 'delay 0.8' \
  -e "tell application \"System Events\" to keystroke \"$FRAGMENT\"" \
  -e 'delay 4' \
  -e 'tell application "System Events" to key code 48' \
  -e 'delay 2' \
  -e 'tell application "TextEdit" to get text of document 1' 2>&1 || true)
TRIMMED=$(printf '%s' "$RESULT" | tr '\n' ' ' | sed -e 's/[[:space:]]*$//')

echo "--- resulting text ---"
echo "$TRIMMED"
echo "----------------------"
if [[ "$TRIMMED" == *"dog"* ]]; then
  echo "PASS: ghost shown and Tab accepted the completion."
  STATUS=0
else
  echo "FAIL: expected the completion (\"dog\") to be accepted via Tab."
  echo "(If a literal tab was inserted instead, no ghost was showing.)"
  STATUS=1
fi

echo "--- Autocomplete log lines ---"
grep -a "Autocomplete" ~/Library/Logs/Polisher/probe.log 2>/dev/null | tail -6 || echo "(log not found)"

echo "=== 5. cleanup ==="
defaults write com.aaroncross.polisher autocompleteEnabled -bool false
exit "$STATUS"
