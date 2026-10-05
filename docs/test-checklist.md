# Phase 0 test checklist

Run each app through the same script. Use **throwaway text only** for the
write test (⌘⇧U). Work in a scratch document / draft you can delete.

Test sentence (covers case, punctuation, selection edges):

```
the quick brown fox jumps over the lazy dog. this sentense has errrors and
ITS SECOND LINE should stay exactly as-is when you change the first.
```

## Per app

App: __________  Version: __________  Date: __________

1. **Launch + focus**
   - [ ] Open the app, click into a text field. Log shows `Watching <app>`?
   - [ ] Probe auto-fires on focus change? (Or press ⌘⇧P.)
2. **Read (⌘⇧P with the test sentence selected)**
   - [ ] `valueLen` matches the text length?
   - [ ] `valuePreview` matches what you see?
   - [ ] `sel=` matches your selection (location+length)?
   - [ ] `role=` is sensible (AXTextArea / AXTextField / AXWebArea…)?
3. **Bounds (⌘⇧O)**
   - [ ] Red box appears?
   - [ ] It outlines the selection **exactly** (not offset, not the whole field)?
   - [ ] Repeat with a multi-line selection — box still right?
   - [ ] Scroll the document, probe again — bounds track the scroll position?
4. **Write (⌘⇧U, then ⌘Z in the host app)**
   - [ ] Log says PATH A or PATH B succeeded + verified?
   - [ ] Only the selection changed — surrounding text byte-identical?
   - [ ] Host app Undo (⌘Z) restores the original cleanly?
5. **Clipboard fallback (menu → Clipboard Probe, with a selection active)**
   - [ ] Log shows the copied text?
   - [ ] Your previous clipboard contents were restored afterwards?
6. **Notes**: anything weird — lag, wrong element (e.g. AX returns the window,
   not the editor), bounds off by a line height, web-area needs a click first…

## Verdict per app

Copy the row into `docs/app-compat-matrix.md`:

- **Read**: yes / partial (what's missing) / no
- **Bounds**: exact / offset / no
- **Write**: path A / path B / no
- **Clipboard fallback**: yes / no
- **Verdict**: INLINE candidate / FLOATING-EDITOR fallback / SKIP

Priority order: TextEdit → Notes → Mail → Safari (web text area) → Chrome
(web text area) → Pages → Word → Slack → Notion → Obsidian → VS Code.
