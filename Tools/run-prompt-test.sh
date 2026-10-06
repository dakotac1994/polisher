#!/usr/bin/env bash
# One-command prompt-variant test: pull latest, run all variants against
# the local model, print a copy-paste summary block at the end.
# Needs the local server on :8080 (./Tools/run-gemma-local.sh).
set -euo pipefail
cd "$(dirname "$0")/.."
echo "--- pulling latest ---"
git fetch origin && git reset --hard origin/main
echo "--- running prompt variants ---"
python3 Tools/test-prompt.py
