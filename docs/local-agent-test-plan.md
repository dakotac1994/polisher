# Polisher — Local Agent Test Plan (v0.4)

Instructions for an AI agent running **on Aaron's Mac** (macOS 26.6.2,
M3 Pro, 3 displays). Work top to bottom. Record everything in the report
template at the end.

## 0. Prerequisites

1. Repo is at `/opt/code/gh/dakotac1994/polisher` and on latest `main`:
   `git fetch origin && git reset --hard origin/main`
2. Build and launch:
   `swift build -c release && ./Scripts/bundle.sh && open build/Polisher.app`
   Confirm the **✦ Polisher** menu-bar icon appears.
3. **Accessibility grant** (required after every rebuild — ad-hoc signing
   changes the app identity; the old entry can't be removed via Settings,
   and the permission prompt is often suppressed, so do this manually):
   System Settings → Privacy & Security → Accessibility → **+** →
   select `/opt/code/gh/dakotac1994/polisher/build/Polisher.app` → Open →
   toggle ON.
4. **Local model server**: `./Tools/run-gemma-local.sh` in a separate
   terminal (uses the cached Gemma 4 GGUF in `~/.cache/huggingface/hub`;
   nothing is downloaded). Polisher also auto-starts it for ⌘⇧F and ⌘⇧I.
   Verify: `curl -s http://localhost:8080/health` → `{"status":"ok"}`.
5. Polisher Settings… (menu bar): engine = **Local server**,
   base URL `http://localhost:8080/v1`, model `gemma-4-local`.
6. For GUI scripting below, the app hosting you (Terminal / your agent
   runner) also needs Accessibility permission, or `System Events`
   keystrokes will fail. Grant it the same way as step 3.

## 1. Headless checks (no GUI needed)

- `swift test` — all unit tests must pass.
- `./Tools/run-regression.sh` (server from step 4 running) — must end
  with `REGRESSION PASSED: parse 100%, no false edits, all error cases
  improved`. If it fails, paste the failing case lines from the output.

## 2. ⌘⇧F — Fix in Place (TextEdit)

For each sentence: open TextEdit, new document, type the sentence, select
it (⌘A), then fire the hotkey:

```bash
osascript -e 'tell application "System Events" to key code 3 using {command down, shift down}'
```

Wait ~5 s (Gemma check + apply), then read the result back:

```bash
osascript -e 'tell application "TextEdit" to get text of document 1'
```

| # | Input | Expected HUD | Expected text |
|---|-------|--------------|---------------|
| 1 | `Helo wodlr` | `Applied 1 fix ✓` | `Hello world` (model spelling variants such as `Help world` are acceptable model variance, not a code fail) |
| 2 | `I must goes to home to eats emails.` | `Applied N fix(es) ✓` | grammar fixed (`go`, `eat`) |
| 3 | `Hell, wordl` | `Applied N fix(es) ✓` | `Hello, world` |
| 4 | `They go to school by bus.` | `No issues found ✓` | unchanged |
| 5 | `Maria sent $1,250 on 2026-10-05.` | `No issues found ✓` | unchanged |

Record: HUD message shown, final text, and whether the surrounding text
stayed byte-identical. Any `Couldn't apply — text changed or app refused
the write` is a **fail** — note the exact sentence and app.

## 3. ⌘⇧I / ⌘⇧J — Inline suggestions (TextEdit)

1. Enable: Polisher menu → **Inline Suggestions (⌘⇧I)** (checkmark appears).
2. In a new TextEdit document, type: `I musts to go to homes to eat a meal`
   then stop typing and wait ~3 s.
3. Expect: wavy **orange underlines** beneath the errors + a HUD pill
   `N suggestions — ⌘⇧J to review`.
4. Open the card:
   `osascript -e 'tell application "System Events" to key code 38 using {command down, shift down}'`
   Expect a **Polisher — Suggestions** panel with `original → replacement`
   rows and Apply buttons.
5. Click **Apply All** (click at the button via mouse, or press it with
   keyboard navigation). Expect the text corrected and underlines gone.
6. Type one more character anywhere → underlines must clear and a new
   check runs on the next pause.

Failure notes to capture: underlines appear but no HUD; underlines vanish
before ⌘⇧J (grab the `Inline:` lines from the log, step 6); card shows but
Apply does nothing; text corrupted outside the edited words.

## 4. ⌘⇧E — Floating Editor (smoke)

Select text in TextEdit → ⌘⇧E → **Check** → per-row **Apply** works →
**Paste Back** returns corrected text to TextEdit. Try one Rewrite preset
(e.g. Concise).

## 5. App compatibility matrix

Repeat test 2 (sentences 1 and 4) in **Notes**, **Mail** (compose window),
and a **Safari** text area. For each app record: ⌘⇧F result (applied /
no-issues / couldn't-apply), and whether ⌘⇧I underlines appear.
Append results to `docs/app-compat-matrix.md` in the repo.

## 6. Multi-display

Move the TextEdit window to each of the 3 displays (external main,
built-in, second external), type an error sentence with inline on, and
confirm the underlines sit under the right words on every display.

## 7. Log capture on any failure

Open the log: Polisher menu → **Show Log Window (⌘⇧L)**, or read
`~/Library/Logs/Polisher/probe.log`. Include the last ~30 lines with any
failure report — lines starting `FixInPlace:` / `FixInPlace write:` /
`Inline:` name the exact failing stage.

---

## Report template

```markdown
## Polisher v0.4 test report — <date>

Environment: <macOS version, server model, Polisher commit>

### Headless
- swift test: PASS / FAIL (<notes>)
- run-regression.sh: PASS / FAIL (<notes>)

### ⌘⇧F (TextEdit)
| # | HUD | final text | surrounding intact | verdict |
### Inline ⌘⇧I / ⌘⇧J
- underlines appeared: Y/N; HUD nudge: Y/N; card opened: Y/N;
  Apply All result: <text after>
### ⌘⇧E smoke: PASS / FAIL
### App matrix: Notes …, Mail …, Safari …
### Multi-display: PASS / FAIL (<notes>)
### Failures (with log excerpts)
```

**Rules for the tester:** never edit the text under test by hand between
steps; if a step fails twice in a row, move on and note it; do not "fix"
Polisher's code — report only.
