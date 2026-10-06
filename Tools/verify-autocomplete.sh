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

echo "=== 3. clear the stale Accessibility TCC entry (ad-hoc signature changes every build) ==="
pkill -x Polisher 2>/dev/null || true
sleep 1
tccutil reset Accessibility com.aaroncross.polisher 2>/dev/null || true

echo "=== 4. launch Polisher ==="
open build/Polisher.app
sleep 2

echo
echo "=== MANUAL STEP ==="
echo "Grant Accessibility: System Settings → Privacy & Security →"
echo "Accessibility → + → select build/Polisher.app → Open → toggle ON."
echo "(The stale entry was cleared above, so this adds the fresh binary.)"
read -r -p "Press Enter when done… "

LOG=~/Library/Logs/Polisher/probe.log
BEFORE=$(wc -l < "$LOG" 2>/dev/null || echo 0)

echo "=== 5. relaunch so everything initializes WITH Accessibility granted ==="
pkill -x Polisher 2>/dev/null || true
sleep 1
open build/Polisher.app
sleep 3

echo "=== 6. verify the grant took (fail fast instead of a doomed test) ==="
if tail -n +"$((BEFORE + 1))" "$LOG" 2>/dev/null | grep -a "Accessibility trusted:" | tail -1 | grep -q "trusted: false"; then
  echo "ABORT: Polisher is not Accessibility-trusted."
  echo "The grant didn't take — likely the + step picked the wrong binary"
  echo "or the toggle is OFF. Redo the MANUAL STEP above, then re-run this script."
  defaults write com.aaroncross.polisher autocompleteEnabled -bool false
  exit 1
fi
echo "Accessibility trusted ✓"

echo "=== 7. wait for the model server (cold start can take a while) ==="
for i in $(seq 1 60); do
  if curl -sf -o /dev/null http://localhost:8080/v1/models 2>/dev/null; then
    echo "model server up ✓"
    break
  fi
  if [ "$i" -eq 60 ]; then
    echo "WARNING: model server not responding; completions may fail."
  fi
  sleep 2
done

echo "=== 8. autocomplete test in TextEdit (takes ~10s) ==="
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

echo "--- Autocomplete log lines (last 14) ---"
grep -a "Autocomplete" ~/Library/Logs/Polisher/probe.log 2>/dev/null | tail -14 || echo "(log not found)"

echo "=== 9. cleanup ==="
defaults write com.aaroncross.polisher autocompleteEnabled -bool false
exit "$STATUS"
