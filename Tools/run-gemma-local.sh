#!/usr/bin/env bash
# Serve the locally cached Gemma 4 GGUF with llama-server (llama.cpp),
# then PolisherEval / the app can talk to it as an OpenAI-compatible
# endpoint at http://localhost:8080/v1 — no download needed.
#
# Finds, in order:
#   1. $GEMMA_GGUF (explicit path)
#   2. Hugging Face cache: unsloth gemma-4 E2B/E4B *-it-*.gguf (not the mtp draft)
#   3. ~/models/*.gguf matching gemma
#
# Usage:
#   ./Tools/run-gemma-local.sh            # serve on :8080 (foreground)
#   PORT=8081 ./Tools/run-gemma-local.sh
set -eu
cd "$(dirname "$0")/.."

PORT="${PORT:-8080}"

find_gguf() {
  if [ -n "${GEMMA_GGUF:-}" ] && [ -f "$GEMMA_GGUF" ]; then
    echo "$GEMMA_GGUF"; return 0
  fi
  local hf="$HOME/.cache/huggingface/hub"
  if [ -d "$hf" ]; then
    # Prefer E4B over E2B if both exist; skip the mtp- draft files.
    local f
    f=$(find "$hf" -path "*gemma-4*" -name "*.gguf" ! -name "mtp-*" ! -name "mmproj-*" 2>/dev/null | sort | tail -1 || true)
    if [ -n "$f" ]; then echo "$f"; return 0; fi
  fi
  if [ -d "$HOME/models" ]; then
    local f
    f=$(find "$HOME/models" -iname "*gemma*.gguf" ! -name "mtp-*" ! -name "mmproj-*" 2>/dev/null | sort | tail -1 || true)
    if [ -n "$f" ]; then echo "$f"; return 0; fi
  fi
  return 1
}

GGUF="$(find_gguf || true)"
if [ -z "$GGUF" ]; then
  echo "No local Gemma 4 GGUF found. Either:" >&2
  echo "  - set GEMMA_GGUF=/path/to/model.gguf" >&2
  echo "  - or: ollama pull gemma4:e4b  (then use the Ollama endpoint instead)" >&2
  exit 1
fi

if ! command -v llama-server >/dev/null 2>&1; then
  echo "llama-server not found. Install llama.cpp:  brew install llama.cpp" >&2
  exit 1
fi

echo "Serving: $GGUF"
echo "Endpoint: http://localhost:$PORT/v1  (model name for clients: gemma-4-local)"
echo "Eval: .build/debug/PolisherEval --corpus Tests/EvalCorpus/corpus.json --engine http --base-url http://localhost:$PORT/v1 --model gemma-4-local --out /tmp/gemma-local.json"
exec llama-server -m "$GGUF" --port "$PORT" --ctx-size 8192 --alias "gemma-4-local"
