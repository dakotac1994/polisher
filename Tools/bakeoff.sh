#!/usr/bin/env bash
# Batch engine bake-off over local Ollama models.
#
# Usage:
#   ./Tools/bakeoff.sh                 # quick screen: 25 cases/category (125 total) per model
#   ./Tools/bakeoff.sh --full          # full 200-case corpus per model (slow, final numbers)
#   ./Tools/bakeoff.sh --models "qwen3.5:4b,qwen3.5:0.8b"
#
# Writes one JSON report per model to /tmp/bakeoff/ and prints a
# comparison table at the end. Requires Ollama serving on :11434.
set -u
cd "$(dirname "$0")/.."

MODE=screen
MODELS="gemma4:e4b,gemma4:e2b,qwen3.5:4b,qwen3.5:0.8b,LiquidAI/lfm2.5-2.6B:latest,softw8/LFM2.5-1.2B-Instruct-Q4_K_M:latest,minicpm5-2b:latest,SparkLLM/Spark-X2.5-1.7B:latest,lfm2.5-350m-chat:latest"
while [ $# -gt 0 ]; do
  case "$1" in
    --full) MODE=full ;;
    --models) MODELS="$2"; shift ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
  shift
done

mkdir -p /tmp/bakeoff
swift build 2>&1 | tail -1

IFS=',' read -ra MODEL_ARR <<< "$MODELS"
for model in "${MODEL_ARR[@]}"; do
  safe=$(echo "$model" | tr '/:' '__')
  out="/tmp/bakeoff/${safe}.json"
  echo ""
  echo "=== $model -> $out ==="
  if [ "$MODE" = "full" ]; then
    .build/debug/PolisherEval --corpus Tests/EvalCorpus/corpus.json \
      --engine http --base-url http://localhost:11434/v1 --model "$model" --out "$out"
  else
    .build/debug/PolisherEval --corpus Tests/EvalCorpus/corpus.json \
      --engine http --base-url http://localhost:11434/v1 --model "$model" \
      --max-per-category 25 --out "$out"
  fi
done

echo ""
echo "=== Bake-off summary ($MODE) ==="
python3 - <<'PYEOF'
import glob, json
rows = []
for path in sorted(glob.glob("/tmp/bakeoff/*.json")):
    try:
        r = json.load(open(path))
    except Exception:
        continue
    rows.append((r["engine"], r["exactMatchRateErrors"], r["improvementRateErrors"],
                 r["falseEditRateClean"], r["parseSuccessRate"], r["latencyP95Ms"]))
print(f"{'engine':58} {'exact':>6} {'impr':>6} {'falseEd':>8} {'parse':>6} {'p95ms':>7}")
for name, exact, impr, false_ed, parse, p95 in rows:
    print(f"{name[:58]:58} {exact*100:5.1f}% {impr*100:5.1f}% {false_ed*100:7.1f}% {parse*100:5.1f}% {p95:7.0f}")
print("\nGates: parse >= 99%, false-edit <= 2%, p95 < 1500 ms. Higher exact/improved is better.")
PYEOF
