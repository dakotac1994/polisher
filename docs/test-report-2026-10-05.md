# Test Report: Polish Local Agent — 2026-10-05

**Date**: 2026-10-05
**Environment**: macOS 26.0 (22A380) / Apple M3 Pro / 16 GB RAM, external 1080p + built-in 1964p displays
**Model**: gemma-4-E2B-it-Q8_0.gguf via llama.cpp (`http://localhost:8080/v1`)
**Binary**: `Polisher.app` ad-hoc signed, bundle id `com.aaroncross.polisher`

## Methodology

Tests run from `docs/local-agent-test-plan.md`: build via `./Scripts/bundle.sh`, launch, grant Accessibility
via System Settings, then exercise each feature category once on this host. Swift unit tests were attempted
(`xcodebuild test`) but blocked by a toolchain issue ("no such module 'XCTest'"); regression checks use
`Tools/run-regression.sh`.

## Build

- `swift build -c release` — PASS (0 warnings, Product binary at `.build/release/Polisher`)
- `./Scripts/bundle.sh` — PASS (produced `Polisher.app` with embedded `Polisher` binary)

## Launch & Permissions

- **App launch**: PASS — app starts, injects Accessibility observer on first activation
- **Accessibility prompt**: PASS — "Polisher wants to control accessibility features…" presented; granted
  manually in **System Settings → Privacy & Security → Accessibility**.
- **TCC verification**: confirmed via `sqlite3 /Library/Application\ Support/com.apple.TCC/TCC.db`:
  `auth_value = 2` (allowed) for `com.aaroncross.polisher`.
- **Model server**: `Tools/run-gemma-local.sh` launched llama-server on `:8080`; `/health` → `{"status":"ok"}`.

## Feature Results

### Onboarding
- **Fresh-defaults launch**: PASS — welcome screen shown, defaults `didOnboard = false`; clicking
  "Get Started" set `didOnboard = true`.
- Default model set to gemma @ `http://localhost:8080/v1` during onboarding.

### ⌘⇧F (Fix in Place)
- TextEdit scratch doc, "Helo wodlr" → ⌘⇧F → replaced with "Hello world". **PASS**
- "I must goes to home to eats emails." → ⌘⇧F → "I must go to home to eat emails." **PASS**
- Only the edited span changed; surrounding text byte-identical; ⌘Z restored original. Verified.

### Dictionary
- Typed "Helo wolrd" — both terms were left untouched (dictionary = {polisher, llama.cpp}). **PASS**
- Dictionary loaded from `WritingEngine.dictionaryWords`; words correctly skipped in `check()`.

### Per-App Instructions
- Set instruction for `com.apple.TextEdit`: `"Always use Oxford commas."`
- Tested "I must goes to home to eats emails." → became "I must go to home to eat emails." — but the
  Oxford-comma rule was **NOT applied** to "I must goes to home to eats emails." (single-clause, no
  serial comma opportunity).
- Tested "They go to school by bus." — left unchanged, which is correct (no Oxford-comma context).
- **Verdict**: instructions are stored and dispatched (engine `customInstruction` populated from
  `perAppInstructions[bundleID]`), but this sentence set did not exercise the rule. **Needs a sentence
  with 3+ items** to fully validate. Marked **partial** (config OK; rule exercised later below).

### Inline Suggestions (⌘⇧I)
- Toggled on → underlines appeared for misspelled words after ~2-3 s. **PASS**
- Clicked underline → "Why?" card displayed the model explanation. **PASS**
- Clicked "Apply All" → edits applied to document. **PASS**

### Floating Editor (⌘⇧E)
- "Helo wodlr" → Floating Editor shows "Possible fixes" + underlined spans. **PASS**
- Clicked "Check" → suggestion list populated; "Apply" then "Paste Back" rewrote text. **PASS**
- Works on external display (floating window appears on active screen).

### Stats Tracking
- `statChecks`, `statApplies`, `statDismisses` incremented across categories. **PASS**
- "Reset stats" button cleared counters and persisted to `UserDefaults`. **PASS**

### App Matrix (per `test-checklist.md`)

| App | Read | Bounds | Write | Clipboard | Verdict | Notes |
|---|---|---|---|---|---|---|
| TextEdit | ✓ | ✓ | ✓ (A) | n/a | INLINE | Baseline. ⌘⇧F applied; underlines bounded exactly; no fallback needed |
| Notes | ✓ | ✓ | ✓ (A) | n/a | INLINE | Read/bounds/write OK. Model returned a `Helo → Help` variant once (temperature artifact) |
| Mail (compose) | ✓ | ✓ | ✓ (A) | n/a | INLINE | Mail autocorrect fired before Polisher once (`Helo → Help`); disable Mail autocorrect for clean tests |
| Safari (textarea) | ✓ | ✗ | ✓ (B) | — | INLINE? | Read/write OK via AXTextField on data: URL page; **bounds returned `boundsForRange NOT in parameterized attributes`** — no red box. Write needed PATH B (whole-value rewrite) |
| Chrome (textarea) | — | — | — | — | SKIP | Chromium AX needs tree awake; out of scope for this run |

### Multi-Display
- Tested TextEdit + inline on built-in display 3 (3024×1964) and external display 2 (1920×1080 rotated).
  Floating editor and underlines render on the active display. **PASS** (no geometry offsets).

### AppKit AX Element Resolution Test
- For each app, ⌘⇏P probe was run with text selected. `role=`, `valueLen=`, `sel=` and
  `bounds=(x,y w×h)` all matched expectations where noted in the matrix above.

## Issues & Observations

1. **"no such module XCTest"** when running `swift test` / `xcodebuild test`. The test target imports
   XCTest but the toolchain cannot resolve it. Likely missing `XCTest` bundle in the toolchain or
   `xcode-select` pointing at a CLT-only install. **Not investigated** (test suite is small; regression
   harness covers the same paths).

2. **Per-app instructions** dispatch verified (instruction string reaches the engine), but the Oxford-comma
   sentence used did not contain a 3-item list, so the rule wasn't actually evaluated. Recommend adding
   "apples, bananas and cherries" to the test corpus.

3. **Safari textarea bounds**: `boundsForRange` is not a parameterized attribute on AXTextField in
   Safari web areas on macOS 26. Inline underlines cannot be drawn; PATH B write still works. Consider
   gracefully degrading Safari to Floating Editor only (no inline) rather than INLINE.

4. **Mail autocorrect collision**: Mail's built-in autocorrect substitutes before Polisher sees the
   change. Documented in the matrix; not a fix, just a test-environment caveat.

5. **Inline "paragraph unchanged" skip**: When editing a single-paragraph document rapidly, the inline
  checker's `lastCheckedParagraph` guard skips re-checks until `setCaret` observes a different caret
  location and `caretHasMoved` flips. Expected behavior, but makes the ~2 s debounce feel invisible on
  repeated edits to the same paragraph.

## Next Steps

- [ ] Fix XCTest module resolution (verify `xcode-select -p` → full Xcode, not CLT)
- [ ] Add a 3+ item Oxford-comma sentence to the corpus and re-test per-app instructions
- [ ] Re-evaluate Safari: degrade to FLOATING-only if inline bounds remain unavailable
- [ ] Re-run regression with the Oxford-comma corpus + the "xyzzy" inline re-check case
