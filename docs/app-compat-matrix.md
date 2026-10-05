# App compatibility matrix

Filled in from Phase 0 spike runs (see `test-checklist.md`).
Verdicts decide Phase 3 scope: INLINE = underlines + cards in-app;
FLOATING = hotkey sends text to the Floating Editor; SKIP = out of scope.

| App | Read | Bounds | Write | Clipboard | Verdict | Notes |
|---|---|---|---|---|---|---|
| TextEdit | ✓ | ✓ | ✓ (A) | n/a | INLINE | Baseline Cocoa app — all proven 2026-10-05 (⌘⇧F applied, underlines bounded, no fallback needed) |
| Notes | ✓ | ✓ | ✓ (A) | n/a | INLINE | Model variant `Helo → Help` seen once (temperature, not code); read/bounds/write all OK |
| Mail (compose) | ✓ | ✓ | ✓ (A) | n/a | INLINE | Mail autocorrect fired before Polisher once (`Helo → Help`); disable Mail autocorrect for clean tests |
| Safari (textarea) | ✓ | ✗ | ✓ (B) | n/a | INLINE | Read/write OK via AXTextField on a data-URL page; `boundsForRange` is not a parameterized attribute in Safari web areas on macOS 26 → no underlines, but the ⌘⇧J card still lists and applies; write needed PATH B (whole-value rewrite) |
| Chrome (textarea) | ? | ? | ? | ? | ? | Chromium AX needs the tree awake; may need a click first |
| Pages | ? | ? | ? | ? | ? | |
| Microsoft Word | ? | ? | ? | ? | ? | Refine: stale text location after scrolling |
| Slack | ? | ? | ? | ? | ? | Electron; Refine: apply once deleted surrounding text |
| Notion | ? | ? | ? | ? | ? | Electron/web editor |
| Obsidian | ? | ? | ? | ? | ? | Later: dedicated plugin via local protocol |
| VS Code | ? | ? | ? | ? | ? | Editor buffers are canvas-ish; expect FLOATING |

## How to read a probe log line

```
PROBE TextEdit [com.apple.TextEdit] role=AXTextArea valueLen=142 sel=10+26 bounds=(320,240) 80x18
```

- `valueLen` + preview = READ works
- `bounds=` = BOUNDS works (then ⌘⇧O confirms geometry visually)
- bounds missing / `boundsForRange NOT in parameterized attributes` = no
  inline underlines in this app, whatever else works
- Write test logs which path succeeded (A = selected-text attribute,
  B = whole-value rewrite) or that the clipboard fallback is required
