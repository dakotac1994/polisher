# Polisher — Real Build Plan

> Phase 0 (AX spike) **done and verified on Aaron's Mac, 2026-10-04** ("it works on macOS").
> This document plans the real build: milestones, module/file layout, engine decision,
> acceptance criteria, and what is deliberately out of scope.
> Decisions already made: **personal tool, local-first, name Polisher, Swift native.**

## Target machine (verified 2026-10-04)

| Fact | Value | Implication |
|---|---|---|
| Hardware | MacBook Pro Mac15,6, arm64 (M3 Pro class) | Apple Silicon — MLX and llama.cpp Metal both viable |
| OS | **macOS 26.6.2** | Apple Foundation Models framework is available (macOS 26+) |
| Toolchain | Swift + Xcode present on the Mac | Local builds possible; CI still the check |
| Displays | 3: external 1080p is **main**, built-in Retina + 2nd external | Overlay geometry must handle multi-display from day one — AX coordinates are relative to the primary display, and the spike's flip used that display only |
| Apps installed | TextEdit, Notes, Mail, Safari, Chrome, Firefox, Brave, Obsidian, Zed, Cursor | Phase 3 priority order set by what's actually here; no Slack/Word/Notion locally (web if needed) |
| Also installed | Refine itself, Ollama-class tools (Llama, Msty Studio) | Useful for side-by-side quality comparisons during the bake-off |

**Open item:** which apps Aaron probed with the spike, and their read/bounds/write
verdicts, are not yet in `app-compat-matrix.md`. The plan assumes the TextEdit-class
Cocoa baseline works; the matrix gets filled as M3 reaches each app, if not before.

## What "real build v1.0" means

A daily-driver, fully offline writing assistant for one user on one Mac:

- Floating Editor: check/rewrite any selected text from any app, paste back
- Fix-in-place hotkey: correct a selection where it sits
- Inline underlines + suggestion cards in TextEdit, Notes, Mail (+ web apps if AX allows)
- One local model, downloaded once; grammar checks with **span edits**, selective apply
- Dictionary, app filters, Explain on demand

**Out of scope for v1:** editor plugins/protocol, autocomplete, snippets, translation
UI (engine can, UI later), TTS, iCloud sync, BYOK, Sparkle/notarization, multi-language
checking (English first; non-English text is detected and left alone), licensing.

## Milestone 0 — Engine bake-off (3–4 focused days) — *do this first*

Local-first lives or dies on the engine. Three credible candidates on this Mac:

| Candidate | Pros | Cons |
|---|---|---|
| **A. Apple Foundation Models** (~3B, built into macOS 26) | Zero download, free, Swift-native, guided generation (`@Generable`) gives guaranteed structured output | 4,096-token context (fine per-paragraph), Apple Intelligence must be enabled, guardrails can false-positive, model behavior changes with OS updates, macOS 26+ only |
| **B. llama.cpp + Qwen3-4B-Instruct GGUF** | Proven indie pattern (embedded llama.cpp + small default model); GBNF grammar = guaranteed valid JSON edits; same GGUF ecosystem as LM Studio; works on macOS 14+ | ~2.5 GB download, XCFramework packaging, C bridging |
| **C. MLX (`mlx-swift-lm`) + Qwen3-4B 4-bit** | Nicest pure-Swift DX, fast on Apple Silicon | Structured-output story weaker than GBNF; SwiftPM MLX ships no metallib (extra build step); Apple Silicon only |

Independent signal (Sep 2026 correction-model benchmark): Qwen3-4B-Instruct is the
starting point; smaller models were not convincing; prompt + semantic guardrails
matter more than shrinking the model. A local-writing-assistant prior-art app also
ships Qwen3 4B for exactly this job.

**Bake-off method:**
1. Build the eval corpus first: `Tests/EvalCorpus/` — 200 paragraphs:
   80 with known grammar errors (expected edits), 60 clean (must produce **zero**
   edits — over-correction is the worst failure), 30 Markdown/code-mixed,
   20 names/numbers/dates that must survive byte-identical, 10 long (3–5 sentences).
2. CLI harness target `PolisherEval` runs the corpus through each engine and reports:
   correction recall, **false-edit rate on clean text**, JSON validity %, latency
   p50/p95 per paragraph, peak RSS.
3. **Decision gate:** primary engine must hit ≥99% valid structured output,
   ≤2% false-edit rate on clean text, p95 < 1.5 s/paragraph on this Mac.
4. Expected outcome (to be proven, not assumed): **B primary** (control + GBNF),
   **A as zero-download fast path** where available, C only if it clearly beats B.
   Whichever loses stays behind the `InferenceEngine` protocol, not deleted.

Deliverable: `docs/engine-decision.md` with the numbers.

## Milestone 1 — Inference core + Floating Editor → v0.2 (8–10 focused days)

### Repo restructure

```
Sources/
  PolisherCore/     ranges, word-diff (Myers), Markdown/code masking, edit validation  [exists, grows]
  Inference/        InferenceEngine protocol, LlamaCppEngine, FoundationModelsEngine,
                    ModelManager (download + SHA-256 + resume), prompt templates, GBNF grammar
  Polisher/         app: AXEngine (from spike), OverlayUI, FloatingEditor, Settings, AgentShell
Tests/
  PolisherCoreTests/  diff/masking/range golden tests
  EvalCorpus/         the 200-paragraph corpus + expected edits
```

### Key contracts (already designed in the master plan, now binding)

- Inference returns **span edits only** for grammar:
  `{"edits":[{"start":12,"end":17,"replacement":"their","type":"grammar"}]}`
  — offsets against the exact text sent; temperature 0; GBNF/`@Generable` enforced.
- **Validation layer (PolisherCore)** rejects an edit batch if: ranges are stale
  (text changed since send), edits overlap, >30% of characters change on a grammar
  task, or a protected span (number, name, URL, code) is altered. Rejected = no
  suggestions shown. Silence beats wrong suggestions.
- Explain is a **separate lazy call**, only when clicked.

### Floating Editor UI

- `NSPanel`, non-activating, always-on-top, remembers position **per display**
- Opens via **⌘⇧E** with the current selection (AX selected text first; clipboard
  Cmd+C path as fallback — both proven by the spike)
- NSTextView editor, Check / Rewrite (preset menu) / Apply edits individually or
  all / Copy / Paste-back buttons, word count, engine status pill
  (Downloading… / Ready / Error), undo history
- Settings window (SwiftUI): engine picker, model management, custom instruction,
  dictionary editor, app filters, probe-mode toggle (keeps the Phase 0 hotkeys)

### Model management

- Pinned model (exact repo/revision + SHA-256 recorded in code), resumable
  `URLSession` download to `~/Library/Application Support/Polisher/Models/`,
  hash verify, disk-space check, corrupt-file re-check on launch

**Acceptance:** write a real email end-to-end in the Floating Editor, airplane
mode on, on Aaron's Mac; eval corpus false-edit rate within gate.

## Milestone 2 — Fix-in-place → v0.3 (4–5 focused days)

- **⌘⇧F**: take selection (AX) → check → apply edits in place
- Apply uses the spike's proven paths in order: A) selected-text attribute,
  B) whole-value rewrite + selection restore, C) clipboard paste-back with
  pasteboard save/restore
- Pre-apply re-validation (text must still match), post-apply read-back verify
- HUD pill result: "3 fixes applied" / "No changes" / "Couldn't apply here — opened editor"
- Every apply logs before/after hashes (never full text) for the corruption audit

**Acceptance:** 50 selections across TextEdit/Notes/Mail/Safari with zero
surrounding-text changes (byte-diff check outside the selection).

## Milestone 3 — Inline suggestions → v0.4 (15–20 focused days) — the moat

- Production `AXEngine`: observer per frontmost app, focus/value/selection
  notifications, debounce 300–800 ms, check paragraph-at-caret first,
  `actor` scheduler with cancellation, result cache keyed by text hash
- Per-app adapter table (bundle ID → read/bounds/apply strategy + quirks),
  seeded from the spike: TextEdit/Notes/Mail first, then Safari/Chrome web areas,
  Obsidian last (Electron; Floating Editor may stay its answer)
- **Overlay:** one transparent `NSPanel` per screen; wavy underlines at
  bounds-for-range; grammar vs fluency colors; recomputed on scroll/window-move;
  hidden the moment bounds go stale. Multi-display conversion explicitly tested
  on Aaron's 3-display setup (external main is the tricky case)
- **Suggestion card:** popover at the underline, word-level diff, per-hunk
  toggles (selective apply), Apply / Dismiss / Explain, Tab/Esc/arrows per
  settings; Apply = M2's apply path
- App filters, manual-mode toggle, pause-on-battery

**Acceptance:** daily-driver in Notes + Mail for 3 days; zero corruption
incidents; underlines track scrolling without visible drift in TextEdit/Notes.

## Milestone 4 — Polish → v1.0 (8–10 focused days)

- Explain UI, rewrite presets in editor (Professional, Friendly, Concise,
  Confident, Simpler, Expand + custom)
- Dictionary UI, per-app custom instructions
- Local-only stats (checks run, edits accepted/dismissed — counts, never text)
- First-run onboarding window (Accessibility → model download → try-it)
- Release via existing workflow; optional DMG script; `v1.0.0` (drop pre-release flag)

**Total: ~38–49 focused days.** At evening/weekend pace that's roughly 2–3
calendar months; M1 alone (~2 weeks in) is already useful every day.

## Cross-cutting rules

1. **Never apply blind.** Every write path re-validates against live text first.
2. **Fail silent.** Bad JSON, stale ranges, engine timeout → no suggestions, log why.
3. **No text leaves the Mac.** No telemetry; logs hold previews/hashes only.
4. **CI is the build check** (macos-14 today; add a macos-26 job when FM lands —
   Foundation Models code must be availability-gated so the 14 runner still builds).
5. **The eval corpus gates prompt/model changes.** Any prompt edit re-runs it.

## Decisions for Aaron (defaults chosen; say the word to change)

1. **Minimum OS:** this Mac is on 26.6.2 and it's a personal tool →
   *default: build for macOS 26 first* (FM available, fewer availability checks),
   keep the architecture macOS 14-compatible in case. Alternative: strict 14 floor.
2. **Engine if the bake-off ties:** zero-download Apple FM vs controllable GGUF →
   *default: controllability wins (GGUF primary), FM fast path.*
3. **Which apps did the spike pass in?** Tell me (or fill the matrix) and M3's
   app order adjusts; otherwise TextEdit → Notes → Mail stands.
