#!/usr/bin/env bash
# Live-model regression for the failures Aaron reported on 2026-10-05.
#
# Unlike the XCTest suite (which runs in CI without a model), this script
# exercises the REAL local model through PolisherEval. It needs a running
# OpenAI-compatible server — by default the local Gemma llama-server:
#
#   Tools/run-gemma-local.sh &          # or any compatible server
#   Tools/run-regression.sh
#
# Overrides: BASE_URL (default http://localhost:8080/v1),
#            MODEL    (default gemma-4-local)
#
# Gates: 100% parse success, 0% false edits on clean/protected cases, and
# every error case must move closer to its expected text. A model that
# returns no edits for "I must goes to home to eats emails." fails here.
set -euo pipefail
cd "$(dirname "$0")/.."

BASE_URL="${BASE_URL:-http://localhost:8080/v1}"
MODEL="${MODEL:-gemma-4-local}"
REPORT="$(mktemp -t polisher-regression.XXXXXX.json)"
trap 'rm -f "$REPORT"' EXIT

swift build
.build/debug/PolisherEval \
  --corpus Tests/EvalCorpus/regression.json \
  --engine http --base-url "$BASE_URL" --model "$MODEL" \
  --out "$REPORT"

python3 - "$REPORT" << 'EOF'
import json, sys
r = json.load(open(sys.argv[1]))
failures = []
if r["parseSuccessRate"] < 1.0:
    failures.append(f"parse success {r['parseSuccessRate']:.1%} < 100%")
if r["falseEditRateClean"] != 0.0:
    failures.append(f"false-edit rate {r['falseEditRateClean']:.1%} != 0%")
for case in r["cases"]:
    if case["category"] == "errors" and not case["improved"]:
        failures.append(f"{case['id']}: not improved "
                        f"(proposed={case['editsProposed']}, applied={case['editsApplied']}, "
                        f"dropped={case['droppedAnchors']})")
if failures:
    print("REGRESSION FAILED:")
    for f in failures:
        print(" -", f)
    sys.exit(1)
print("REGRESSION PASSED: parse 100%, no false edits, all error cases improved")
EOF
