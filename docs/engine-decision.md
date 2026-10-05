# Engine decision (Milestone 0 — resolved without a full bake-off)

**Date:** 2026-10-04 · **Status:** decided · Supersedes the bake-off plan in
`engine-bakeoff.md` (kept for the record).

## What we learned from the field instead of benchmarking

- **Cotypist** (the closest shipping comparable for local-first Mac writing
  assistance) runs **llama.cpp + Gemma 4** on-device: the E2B model by
  default (~1 GB active memory), E4B on stronger Macs (~2.5 GB). Source:
  Cotypist press kit ("llama.cpp + Gemma 4 · runs locally") and the
  developer's Product Hunt answers.
- **Refine** offers local **Gemma 4 / Qwen 3.5** models plus BYOK — i.e. the
  product ships a small local model and lets users bring bigger ones. It
  does not depend on Apple Foundation Models.
- Open-source precedent (TabType) uses Qwen3-4B via MLX — same size class.

Convergent answer: **embed llama.cpp with a Gemma 4-class GGUF (E4B primary
on Aaron's M3 Pro, E2B fallback), no server process, no Ollama dependency
in the shipped app.**

## Decisions

1. **Product engine:** embedded llama.cpp + Gemma 4 E4B GGUF (GBNF/JSON
   constrained output), downloaded on first run. This is a Milestone 2+
   integration task; until then the app talks to a local server.
2. **Development/testing engine (now):** Ollama `qwen3.5:4b` over the
   OpenAI-compatible HTTP engine — already the app default. Aaron's Mac
   has a shelf of smaller models (LFM2.5 1.2B/2.6B, MiniCPM 2B, Qwen3.5
   0.8B); the eval harness can screen them, but they no longer gate the
   roadmap.
3. **Apple Foundation Models:** engine stays in the tree (Settings choice),
   but it is **not** the default and not required: Aaron keeps Apple
   Intelligence disabled, and hosted CI runners report it unavailable too.
   FM numbers, if ever wanted, need a Mac with Apple Intelligence on.
4. **Eval harness:** kept as a regression/smoke tool (noop baseline,
   `--max-per-category` screens, concurrent runner) — prompt or model
   changes must not regress the gates, but we no longer need a 200-case
   bake-off to choose the engine.

## Why the first Qwen run crawled (fixed)

The HTTP engine sent no output cap and no reasoning control, so Qwen3.5's
thinking mode could burn thousands of tokens before emitting JSON, one
case at a time, with no progress output. Fixes shipped with this doc:
`max_tokens: 1024`, `reasoning_effort: "none"`, 60 s timeout, 4-way
concurrent eval with `…n/total` progress prints.

## Eval data on record

- noop baseline (2026-10-04, Aaron's Mac): 0.0% false edits, 0 exact —
  scorer validated.
- FM: unavailable on Aaron's Mac (Apple Intelligence disabled by choice).
- **Qwen3.5:4b via Ollama, full 200 cases (2026-10-04, prompt v1):**
  parse 100%, exact-match 70.8%, improved 81.7%, **false-edit rate 13.8%
  (gate ≤2% — fail)**, p50/p95 latency 3.6 s / 4.7 s per case (gate
  <1.5 s — fail). Verdict: correction quality is genuinely good, but the
  model is too eager to edit correct text and too slow per paragraph via
  Ollama. Two follow-ups from this: prompt v2 (conservative, when-in-doubt
  don't edit) and the Gemma 4 comparison.
- Gemma 4 via Ollama: `gemma4:e4b` (9.6 GB) / `gemma4:e2b` (7.2 GB) —
  pull and eval with `--model gemma4:e4b`; head-to-head vs Qwen under
  prompt v2 decides the default server model while the embedded
  llama.cpp + Gemma 4 engine is built.
- **Local GGUF already on Aaron's Mac (2026-10-05):** unsloth
  `gemma-4-E2B-it-UD-Q4_K_XL.gguf` (+ MTP draft) in the Hugging Face
  cache — reusable today with zero download via
  `./Tools/run-gemma-local.sh` (llama-server on :8080, the same runtime
  the shipped app will embed).
- **Gemma 4 E2B (Q8_0, ggml-org GGUF) via llama-server, prompt v2 —
  full 200 (2026-10-05):** parse 100%, exact 56.7%, improved 81.7%
  (ties Qwen), **false-edit 0.0%** (Qwen: 13.8%), p50/p95 1.8 s / 2.4 s
  (Qwen: 3.6/4.7 s). Caveat: Gemma ran prompt v2, Qwen prompt v1 — but
  0 false edits across all 80 clean/protected cases plus 2× speed makes
  this decisive enough. **Decision: Gemma 4 E2B via llama-server is the
  default server engine now** (app defaults updated: `localhost:8080/v1`,
  model `gemma-4-local`); E4B remains the upgrade path; Qwen3.5:4b via
  Ollama stays available in Settings. Known gaps to close: Gemma
  proposes no edits on one error family (8 consecutive error cases) and
  long-text exact match is 1/10 (improved 9/10) — prompt iteration
  targets, gated by this corpus.
