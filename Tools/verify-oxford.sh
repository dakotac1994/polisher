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

echo "=== 1b. unit tests ==="
# The suite is written against swift-testing, which ships with the Command
# Line Tools as well as full Xcode, and Tools/test.sh supplies the CLT-only
# search path and runtime rpaths. Running it here means every end-to-end
# verification round is preceded by the unit suite over the same code that
# origin/main just checked out — a regression fails before the Accessibility
# state is touched.
bash Tools/test.sh

# Only wipe the Accessibility grant when the app is signed ad-hoc. An ad-hoc
# signature's designated requirement is cdhash-based, so the cdhash changes on
# every rebuild and macOS treats the new build as a different app — the grant
# must be redone. A certificate-based requirement is stable across rebuilds,
# so resetting the TCC entry would needlessly throw away a working grant that
# the human only has to set up once.
if codesign -d -r- build/Polisher.app 2>/dev/null | grep -q 'certificate root'; then
    echo "=== 2. keeping the Accessibility TCC entry (stable certificate signature) ==="
    pkill -x Polisher 2>/dev/null || true
    sleep 1
    NEEDS_MANUAL_GRANT=0
else
    echo "=== 2. clear the stale Accessibility TCC entry (ad-hoc signature changes every build) ==="
    pkill -x Polisher 2>/dev/null || true
    sleep 1
    tccutil reset Accessibility com.aaroncross.polisher 2>/dev/null || true
    NEEDS_MANUAL_GRANT=1
fi

echo "=== 3. launch Polisher ==="
open build/Polisher.app
sleep 2

if [ "$NEEDS_MANUAL_GRANT" = "1" ]; then
    echo
    echo "=== MANUAL STEP ==="
    echo "Grant Accessibility: System Settings → Privacy & Security →"
    echo "Accessibility → + → select build/Polisher.app → Open → toggle ON."
    echo "(The stale entry was cleared above, so this adds the fresh binary.)"
    read -r -p "Press Enter when done… "
else
    echo "Signature is stable — reusing the existing Accessibility grant."
fi

LOG=~/Library/Logs/Polisher/probe.log
BEFORE=$(wc -l < "$LOG" 2>/dev/null || echo 0)

echo "=== 4. relaunch so everything initializes WITH Accessibility granted ==="
pkill -x Polisher 2>/dev/null || true
sleep 1
open build/Polisher.app
sleep 3

echo "=== 5. verify the grant took (fail fast instead of a doomed test) ==="
if tail -n +"$((BEFORE + 1))" "$LOG" 2>/dev/null | grep -a "Accessibility trusted:" | tail -1 | grep -q "trusted: false"; then
  echo "ABORT: Polisher is not Accessibility-trusted."
  echo "The grant didn't take — likely the + step picked the wrong binary"
  echo "or the toggle is OFF. Redo the MANUAL STEP above, then re-run this script."
  defaults delete com.aaroncross.polisher perAppInstructions 2>/dev/null || true
  exit 1
fi
echo "Accessibility trusted ✓"

echo "=== 6. set per-app instruction ==="
defaults write com.aaroncross.polisher perAppInstructions -dict-add com.apple.TextEdit "Always use Oxford commas."

echo "=== 7. Oxford test in TextEdit (takes ~15s) ==="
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

echo "=== 8. cleanup test instruction ==="
defaults delete com.aaroncross.polisher perAppInstructions 2>/dev/null || true
exit "$STATUS"
