# M6: Embedded llama.cpp — implementation plan

**Date:** 2026-10-06 · **Status:** planned · **Issue:** #5
**Goal:** run the model in-process. No `llama-server` subprocess, no port,
no cold-start races (the M5 Tab race was a symptom of the subprocess
architecture).

## Decision: download the prebuilt XCFramework (no Xcode needed)

- **Default path:** SwiftPM fetches upstream's prebuilt
  `llama-<tag>-xcframework.zip` for the pinned tag itself — the package
  declares it as a **remote** `.binaryTarget` (URL + SHA-256 checksum), so a
  fresh clone builds with no setup step, locally and in CI, with identical
  bytes. No Xcode, no cmake, no manual download. It's built with Metal on
  and shaders embedded. Verified 2026-10-06: tag `b11445` carries the asset
  with `llama.h` + Metal backend, macOS arm64 slice included.
- **Trade-off (verified):** the prebuilt is made with
  `LLAMA_BUILD_COMMON=OFF`, so it does **not** include `common/`
  chat-template rendering. Phase 3 therefore formats chat prompts in
  Swift: hardcode Gemma 4's `<start_of_turn>`/`<end_of_turn>` format,
  with a **runtime drift check** — at model load, compare
  `llama_model_chat_template()` against the expected template and fall
  back to the HTTP engine (with a log line) on mismatch. Graceful
  degradation for a personal tool; no silent wrongness.
- **Escape hatch:** `./Scripts/build-llama-xcframework.sh --from-source`
  clones at the pinned tag and runs upstream's `build-xcframework.sh`
  macos with `LLAMA_BUILD_COMMON=ON` (full Jinja parity). Needs full
  Xcode.app (Xcode CMake generator; CLT alone fails) + cmake, ~1–3 min.
  The result lands in `Frameworks/llama.xcframework` (gitignored); build
  with `POLISHER_LLAMA_LOCAL=1` to link that local build instead of the
  downloaded one.
- The tag is pinned in `Package.swift` (URL + checksum) and never floats
  (llama.cpp's C API churns — `llama_chat_apply_template` was removed from
  `llama.h` on master in 2026).

### CMake flags

```
-DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_METAL_USE_BF16=ON
-DGGML_BLAS=ON -DGGML_ACCELERATE=ON -DBUILD_SHARED_LIBS=OFF
```
Everything else OFF (no server, examples, tests, vision/mtmd).
`EMBED_LIBRARY=ON` bakes the Metal shaders into the static lib — no
`.metallib` resource to bundle. No entitlements or Info.plist changes
needed (ad-hoc-signed, non-sandboxed; Metal compute needs none).

### Cost

- Binary: ~6–10 MB added (static link, dead-code stripping; .gguf is
  NOT shipped — still discovered in `~/.cache/huggingface/hub`).
- Setup: none for the default path (SwiftPM downloads and verifies the
  artifact on first build, then caches it); ~1–3 min local build for the
  `--from-source` escape hatch. Afterwards the binaryTarget costs nothing
  incremental.

## Architecture

```
Polisher target
├── LlamaCore (new Swift target, actor)
│   └── imports llama (binaryTarget XCFramework)
├── LlamaCppWritingEngine: WritingEngine (new)
└── PolisherSettings.EngineKind += .embedded
```

### LlamaCore actor

Owns all opaque llama.cpp handles. Template: upstream
`examples/llama.swiftui/llama.cpp.swift/LibLlama.swift` (~250 lines).

- `llama_backend_init()` once per process (never freed for the resident
  model).
- `loadModel(url:progress:)` on a background thread with progress
  reporting (E4B load takes seconds — the UI must show it).
- Serial inference: the actor's executor serializes all `llama_decode`
  calls (`llama_context` is not thread-safe; `OpaquePointer`s never
  escape actor isolation).
- **C++ exceptions must not cross into Swift.** Real-world crash
  precedent (pastura #366): a GBNF grammar violation threw
  `std::runtime_error` across the Swift boundary and terminated the app.
  Catch at a C++ shim boundary.
- Logit buffers: consume `llama_get_logits_ith` via `UnsafeBufferPointer`
  in place — never copy (Gemma 4 vocab ~256k ≈ 1 MB/token).

### Sampling

Sampler-chain API (`llama_sampler_chain_init` →
`llama_sampler_chain_add` → `llama_sampler_sample`).

- Greedy / temperature-0: `llama_sampler_init_temp(0.0f)` in the chain.
- Grammar-constrained JSON (the `check()` path): insert
  `llama_sampler_init_grammar(vocab, gbnf, "root")` **before** the
  temp/dist samplers. The grammar sampler doesn't mask special tokens,
  so keep the exception guard regardless.
- GBNF: hand-written grammar string for the fixed edits schema baked
  into the app (no `common/` JSON-schema dependency needed).

### Chat path

`llama_model_chat_template(model, name)` returns the raw template string.
Rendering is done in Swift (phase 3): Gemma 4's
`<start_of_turn>`/`<end_of_turn>` format, hardcoded, with a runtime
drift check against the model's own template string at load time —
mismatch falls back to the HTTP engine with a log line. (Full Jinja via
`common/` remains available through `--from-source` if ever needed.)
System + user messages, same as today's HTTP path.

### LlamaCppWritingEngine

Implements the existing `WritingEngine` protocol — `status()`,
`check()`, `rewrite()`, `explain()`, `complete()` — so every caller
(⌘⇧F, ⌘⇧E, ⌘⇧I/⌘⇧J, ⌘⇧A) works unchanged:

- `check()`: chat with the grammar system prompt + GBNF-constrained
  JSON decode → `parseEditsJSON` (unchanged).
- `complete()`: same system prompt as today, maxTokens 32, same
  single-line/60-char post-processing.
- `status()`: "Ready (embedded, gemma-4-e2b-q8_0)" / "Loading model… %" /
  "No GGUF found".

### Settings & defaults

- `EngineKind` gains `.embedded` ("Embedded llama.cpp"). HTTP and
  Foundation Models stay as choices.
- Default flips to embedded once the gates below pass. Until then,
  embedded is opt-in via Settings.
- `LocalGemmaServer.ensureRunning()` stays for the HTTP fallback path;
  the embedded engine never calls it (call sites already gate on
  `engineKind == .http && localhost:8080`).

## Phases

1. **Plumbing:** `Scripts/build-llama-xcframework.sh` (download-first) +
   Package.swift (`.binaryTarget` + `LlamaCore` target). Gate: `import
   llama` compiles, `llama_backend_init()` runs.
2. **LlamaCore:** model load with progress, tokenize/decode loop,
   greedy sampler chain. Gate: `Tools/measure-complete.py`-equivalent
   in-process completion < 1 s.
3. **Chat + grammar:** `common/` templates, GBNF-constrained `check()`.
   Gate: `parseEditsJSON` accepts output; Oxford-comma case passes.
4. **Engine + Settings:** `LlamaCppWritingEngine`, third engine option,
   status reporting, load-progress UI.
5. **Cutover:** default → embedded; verify scripts
   (`verify-oxford.sh`, `verify-autocomplete.sh`) pass **unmodified**;
   full local-agent test round; ship.

## Gates (must all hold before default flips)

- `measure-complete.py` median < 1 s embedded (today: 263 ms via HTTP).
- `Tools/run-regression.sh` — same bar as today (parse 100%, no false
  edits).
- `verify-oxford.sh` and `verify-autocomplete.sh` PASS unmodified.
- No `llama-server` process spawned during a full test-round session.
- Memory: resident model ≤ ~3 GB on the M3 Pro (E2B default; E4B opt-in).

## Risks

| Risk | Mitigation |
|---|---|
| llama.cpp API churn breaks the build | Pinned tag; never float |
| C++ exception across Swift boundary | Catch in C++ shim (pastura #366) |
| First-launch model load latency | Background load + progress UI; completions queue behind it |
| Metal shader compile stall on first inference | One-time, ms-scale; pre-warm like today |
| Submodule weight in the repo | No submodule — script-clone at pinned tag, both dirs gitignored |
