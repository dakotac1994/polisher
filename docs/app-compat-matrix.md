# App compatibility matrix

Filled in from Phase 0 spike runs (see `test-checklist.md`).
Verdicts decide Phase 3 scope: INLINE = underlines + cards in-app;
FLOATING = hotkey sends text to the Floating Editor; SKIP = out of scope.

| App | Read | Bounds | Write | Clipboard | Verdict | Notes |
|---|---|---|---|---|---|---|
| TextEdit | ? | ? | ? | ? | ? | Baseline Cocoa app — must pass everything |
| Notes | ? | ? | ? | ? | ? | |
| Mail (compose) | ? | ? | ? | ? | ? | Refine's changelog: long-thread replies are slow |
| Safari (textarea) | ? | ? | ? | ? | ? | Web AX tree; bounds known-flaky per app |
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
