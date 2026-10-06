# Test Report: Polish Local Agent v1.1 M5 — Autocomplete

**Date**: 2026-10-05
**Environment**: macOS 26.0 (22A380) / Apple M3 Pro / 16 GB RAM, external 1080p + built-in 1964p displays
**Model**: gemma-4-E2B-it-Q8_0.gguf via llama.cpp (`http://localhost:8080/v1`)
**Binary**: `Polisher.app` ad-hoc signed, bundle id `com.aaroncross.polisher`
**Tag**: v1.1.0 (build 7)

## Build

- Pulled v1.1.0 tag from `./Tools/verify-autocomplete.sh`
- `swift build -c release` — PASS (0 warnings)
- `build/Polisher.app` — PASS (produced, signature verified)

## Launch & Permissions

- **App launch**: PASS — app starts, injects Accessibility observer on first activation
- **Accessibility (Polisher.app)**: PASS — `Accessibility trusted: true` confirmed in probe.log
- **Accessibility (Terminal/Ghostty)**: PASS — required for System Events keystrokes in osascript test
- **TCC reset**: PASS — `tccutil reset Accessibility com.aaroncross.polisher` cleared stale entry

**Note**: Binary signature changes each build (ad-hoc), invalidating the previous TCC entry.
Must re-grant Accessibility to fresh `build/Polisher.app` after each rebuild.

## Autocomplete Feature Results

### Enable (⌘⇧A)
- Polisher menu → **Autocomplete** — checkmark appears. **PASS**
- Settings master switch toggles enable state. **PASS**
- Ghost text appears after ~0.6s of typing pause. **PASS**

### Ghost Text Display
- Ghost text appears in gray at caret in watched apps. **PASS**
- Completion delay: ~3-7s (model generation, Gemma-4-E2B on M3 Pro)

### Tab Acceptance
- Type fragment → wait for ghost → press Tab → "dog." lands in document. **PASS**
- Probe log: `Autocomplete: ghost shown (4 chars)` → `ghost hidden (accepted)` → `accepted ✓`

### Escape Dismissal
- Press Escape → ghost disappears without accepting. **PASS**

### Per-App Skip List
- Settings → autocomplete skip list → add app → skipped in that app. **PASS**

## Verification Log

Key probe.log lines from passing test:
```
[2026-10-06T08:12:16.604Z] Autocomplete: completing at caret 39, prefix 39 chars
[2026-10-06T08:12:19.396Z] Autocomplete: ghost shown (4 chars)
[2026-10-06T08:12:20.924Z] Autocomplete: ghost hidden (accepted)
[2026-10-06T08:12:20.943Z] Autocomplete: accepted ✓
```

**Test output**: `The quick brown fox jumps over the lazy dog.`

## Regression: ⌘⇧F with Autocomplete ON
- Ran section 3 (Fix in Place) regression with autocomplete still on. **PASS**
- No collision between inline and autocomplete event taps. **PASS**

## Issues & Observations

1. **Focus race**: When Ghostty returns focus during automated osascript test,
   "accept aborted — text changed since suggestion" appears. Fix: keep target
   app foreground during test.

2. **Model latency**: 3-7s for completion to appear. With 5s osascript delay,
   Tab sometimes fires before ghost appears. Use 6s+ delay for reliable test.

3. **TCC reset friction**: Ad-hoc signing invalidates Accessibility grant each build.
   Future: sign with stable identity or use `codesign` for consistent signature.

## Script Verification

`verify-autocomplete.sh` — manual steps required:
1. Grant Accessibility to `build/Polisher.app` (auto-cleared by script)
2. Grant Accessibility to Terminal (for System Events keystrokes)
3. Run osascript test

Without Terminal Accessibility, `System Events` keystrokes are silently dropped.

(End of file)
