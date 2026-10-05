# Engine bake-off (Milestone 0)

Harness: `PolisherEval` (Swift CLI) + `Tests/EvalCorpus/corpus.json` (200 cases).
Design note: engines return edits anchored by **exact substring**
(`{"original": "...", "replacement": "..."}`), not character offsets —
small local models count offsets unreliably. `PolisherCore.anchorEdits`
converts anchors to validated span edits; un-anchorable or overlapping edits
are dropped and counted (`anchor drop rate`).

## Run it

Build once: `swift build` (binary at `.build/debug/PolisherEval`).

| Candidate | Command |
|---|---|
| Baseline sanity | `PolisherEval --corpus Tests/EvalCorpus/corpus.json --engine noop --out /tmp/noop.json` — must show 0% false edits, 0 exact matches on errors. If not, the scorer is broken. |
| A. Apple Foundation Models | `--engine fm` — macOS 26+ with Apple Intelligence enabled, built with a macOS 26 SDK. Zero download. |
| B. llama.cpp / GGUF | Start `llama-server -m Qwen3-4B-Instruct-2507-Q4_K_M.gguf --port 8080`, then `--engine http --base-url http://localhost:8080/v1 --model qwen3-4b`. Ollama works too: `ollama pull qwen3.5:4b`, `--base-url http://localhost:11434/v1 --model qwen3.5:4b`. |
| C. MLX | Serve an MLX model OpenAI-compatibly (SwiftLM / basalt / LM Studio with an MLX model), then `--engine http --base-url <its /v1 URL> --model <id>`. Note: this measures model+prompt quality and serving latency; the embedding decision (llama.cpp XCFramework vs MLX Swift package) is a second, packaging-level comparison. |

Add `--limit 20` for a quick smoke run.

## Gates (from the real-build plan)

Primary engine must show, on the full 200:

- parse success ≥ 99%
- false-edit rate on clean+protected ≤ 2%
- latency p95 < 1,500 ms per case on Aaron's Mac
- best exact-match / improvement rates among the candidates

Record the three runs (attach the `--out` JSON summaries) in
`docs/engine-decision.md`, name the primary engine and the fallback, and
note the Apple Intelligence / availability caveats observed.
