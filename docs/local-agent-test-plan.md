# Polisher — Local Agent Test Plan (v1.1)

Instructions for an AI agent running **on Aaron's Mac** (macOS 26.6.2,
M3 Pro, 3 displays). Work top to bottom. Record everything in the report
template at the end. This plan covers the v1.1 (Milestone 5) build:
everything from the v1.0 plan plus **autocomplete** (Cotypist-style ghost
text + Tab to accept, ⌘⇧A).

## 0. Start here: the GitHub issue thread (mandatory)

This is the **first** step, before anything else. All communication with
Spark happens in the test-round issue — not via Aaron, not in chat.

1. Go to `https://github.com/dakotac1994/polisher/issues` and find the
   open issue with the `test-round` label. Read the whole thread first —
   Spark may have left notes, follow-ups, or retest requests there.
2. Comment `Starting test round` when you begin.
3. Comment per-section verdicts as you finish each section below
   (one comment per section is fine).
4. Blocked? Add the `blocked` label and comment with the exact error.
   Don't burn retries.
5. Report-only: do not change code. If a failure needs a code fix, say so
   in the thread and wait — Spark pushes the fix and comments when it's
   ready to retest.

## 1. Prerequisites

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
7. Fresh defaults for a clean run (optional but recommended):
   `defaults delete com.aaroncross.polisher` — this also clears the
   dictionary, per-app instructions, stats, and the onboarding flag, so
   you can test onboarding (step 8) on this launch.

## 1. Headless checks (no GUI needed)

- `swift test` — all unit tests must pass (27 tests, incl. 2 new prompt-builder
  tests for the dictionary). Note: needs Xcode; Command Line Tools alone
  has no XCTest — if `no such module 'XCTest'`, note it as an environment
  limit and rely on `swift build` + the CI run instead.
- `./Tools/run-regression.sh` (server from step 4 running) — must end
  with `REGRESSION PASSED: parse 100%, no false edits, all error cases
  improved`. If it fails, paste the failing case lines from the output.

## 2. Onboarding (fresh launch only)

With fresh defaults (step 7): launch Polisher and confirm the
**Welcome to Polisher** window appears with three sections:
1. Accessibility status (should read ✓ once the grant from step 3 is on).
2. Local model status line + **Start local model** button works.
3. Try-it instructions present.
Press **Get started** — the window must not appear on the next launch.

## 3. ⌘⇧F — Fix in Place (TextEdit)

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

## 4. Dictionary (never-edit words)

1. Polisher menu → Settings… → **Dictionary** field: enter
   `Polisher, llama.cpp` → Save.
2. In TextEdit, select `Polisher is a wrting assistant` and press ⌘⇧F.
3. Expect: `wrting → writing` applied, `Polisher` left untouched.
   (If the model "fixes" a dictionary word anyway, that's a model
   judgment call, not a code bug — but record it.)
4. Clear the dictionary field and Save, so later tests are clean.

## 5. Per-app instructions

1. Settings… → **Per-app instructions**: bundle ID `com.apple.TextEdit`,
   instruction `Always use Oxford commas.` → Add / Update → Save.
2. In TextEdit, select `I bought apples, bananas and cherries.` and press ⌘⇧F.
   Expect: an edit inserting the Oxford comma (`bananas, and cherries`).
   (Model may or may not comply — record the actual behavior.)
3. In Notes, select the same sentence and press ⌘⇧F. Expect: NO Oxford
   comma edit (per-app instruction must not leak into other apps).
4. Remove the per-app entry afterwards so later tests are clean.

## 6. ⌘⇧I / ⌘⇧J — Inline suggestions (TextEdit)

1. Enable: Polisher menu → **Inline Suggestions (⌘⇧I)** (checkmark appears).
2. In a new TextEdit document, type: `I musts to go to homes to eat a meal`
   then stop typing and wait ~3 s.
3. Expect: wavy **orange underlines** beneath the errors + a HUD pill
   `N suggestions — ⌘⇧J to review`.
4. Open the card:
   `osascript -e 'tell application "System Events" to key code 38 using {command down, shift down}'`
   Expect a **Polisher — Suggestions** panel with `original → replacement`
   rows, each with **Apply** and **Why?** buttons, plus **Apply All** /
   **Dismiss**.
5. **Why?** — click it on one row. Expect a small **Why this fix** panel
   with 1–2 sentences naming the rule. (This is a lazy engine call; a
   transient failure is a model/server issue, not necessarily a code bug —
   record the message.)
6. Click **Apply All**. Expect EVERY suggestion applied — the text fully
   corrected and underlines gone. A half-applied result is the old v0.4
   race and must be reported as a fail. (Regression test for the v1.0
   serialized-apply fix.)
7. Type one more character anywhere → underlines must clear and a new
   check runs on the next pause.

Failure notes to capture: underlines appear but no HUD; underlines vanish
before ⌘⇧J (grab the `Inline:` lines from the log, step 10); card shows but
Apply does nothing; text corrupted outside the edited words.

## 7. ⌘⇧E — Floating Editor (smoke)

Select text in TextEdit → ⌘⇧E → **Check** → per-row **Apply** works →
**Paste Back** returns corrected text to TextEdit. Try one Rewrite preset
(e.g. Concise).

## 8. Local stats (counts only)

1. Settings… → **Local stats** section. After running the tests above,
   expect: Checks run > 0, Fixes applied > 0.
2. With the card open (test 6), press **Dismiss** → Suggestions dismissed
   increments by the number of dismissed rows.
3. **Reset stats** → all three read 0. Verify no text is ever shown in
   this section (counts only).

## 9. App compatibility matrix

Repeat test 3 (sentences 1 and 4) in **Notes**, **Mail** (compose window),
and a **Safari** text area. For each app record: ⌘⇧F result (applied /
no-issues / couldn't-apply), and whether ⌘⇧I underlines appear.
`docs/app-compat-matrix.md` is already filled from the v0.4 report —
correct it only where your results disagree.

## 10. Multi-display

Move the TextEdit window to each of the 3 displays (external main,
built-in, second external), type an error sentence with inline on, and
confirm the underlines sit under the right words on every display.

## 11. Log capture on any failure

Open the log: Polisher menu → **Show Log Window (⌘⇧L)**, or read
`~/Library/Logs/Polisher/probe.log`. Include the last ~30 lines with any
failure report — lines starting `FixInPlace:` / `FixInPlace write:` /
`Inline:` name the exact failing stage.

## 14. M5 — Autocomplete ⌘⇧A (new in v1.1)

Autocomplete is **off by default**. It shows gray ghost text at the caret
~0.6 s after typing stops; Tab accepts, Escape dismisses. It needs the
local model server (auto-started at launch when autocomplete is enabled).

Fast path: `./Tools/verify-autocomplete.sh` runs the scripted version of
steps 2–4 below (it handles the Accessibility re-grant dance itself, but
pauses once for the manual `+` step — the terminal running it needs
Accessibility permission for the keystrokes). If you run it manually
instead, do the Accessibility grant from section 1 step 3 first.

1. Enable: Polisher menu → **Autocomplete (⌘⇧A)** — checkmark appears.
   (Toggling twice must return to the off state; off = step 2 shows nothing.)
2. New TextEdit document. Type `The quick brown fox jumps over the lazy`
   and **stop typing**. Wait ~2 s.
   Expect: gray ghost text `dog.` appears right after the caret.
3. Press **Tab**. Expect: `dog.` inserted —
   `The quick brown fox jumps over the lazy dog.` — ghost gone.
   A literal tab character here is a **fail** (ghost wasn't showing or the
   key tap didn't intercept — grab the `Autocomplete:` log lines).
4. New line. Type the fragment again, wait for the ghost, press **Escape**.
   Expect: ghost dismissed, text unchanged.
5. Type the fragment **without pausing** (keep typing steadily) and press
   Tab mid-stream. Expect: a literal tab — ordinary Tab must pass through
   when no suggestion is showing.
6. Ghost showing → type one more character. Expect: ghost disappears
   (stale suggestion invalidated, a new request starts).
7. Per-app skip: Settings… → autocomplete skip list → add
   `com.apple.TextEdit`. Type the fragment in TextEdit — expect NO ghost.
   Remove the entry afterwards.
8. Regression: with autocomplete still on, run section 3 (⌘⇧F) sentence 1
   and section 6 steps 1–3 (inline underlines) — all must still work with
   autocomplete enabled.
9. Disable autocomplete (⌘⇧A, checkmark off) when done.

Failure notes to capture: ghost never appears (check server is up:
`curl -s http://localhost:8080/health`); ghost appears at the wrong
position; Tab inserts a tab AND the completion; ghost text visible in
screenshots of other apps (it must only show in the watched app).
Include the `Autocomplete:` lines from the log (section 11).

## 12. Write the report into the repo and push it

Write the report **directly into the repo** as a new file — do not just
paste it into chat:

1. File name: `docs/test-report-v1.1-<YYYYMMDD>.md`
   (e.g. `docs/test-report-v1.1-20261006.md`). If a report for today
   already exists, append `-2`, `-3`, etc.
2. Use the report template below. Report-only: do not change any code.
3. Commit and push from the repo root:
   ```bash
   cd /opt/code/gh/dakotac1994/polisher
   git add docs/test-report-v1.1-<YYYYMMDD>.md
   git commit -m "Add local-agent test report for v1.1 (<YYYYMMDD>)"
   git push origin main
   ```
   If `git push` asks for credentials, use the repo's existing auth
   (the same method that was used for the initial clone).
4. Tell Aaron the report file name — he will pull it from GitHub.

## 13. Close out

Comment the report file name on the test-round issue thread (step 0) and
mention any disagreements with `docs/app-compat-matrix.md` there.

---

## Report template

```markdown
## Polisher v1.1 test report — <date>

Environment: <macOS version, server model, Polisher commit>

### Headless
- swift test: PASS / FAIL / ENV-LIMITED (<notes>)
- run-regression.sh: PASS / FAIL (<notes>)
- verify-autocomplete.sh: PASS / FAIL (<notes>)

### Onboarding: PASS / FAIL (<notes>)
### ⌘⇧F (TextEdit)
| # | HUD | final text | surrounding intact | verdict |
### Dictionary: PASS / FAIL (<notes>)
### Per-app instructions: PASS / FAIL (<notes>)
### Inline ⌘⇧I / ⌘⇧J
- underlines appeared: Y/N; HUD nudge: Y/N; card opened: Y/N;
  Why? panel: Y/N (<explanation shown>);
  Apply All result: <text after — must be fully corrected>
### ⌘⇧E smoke: PASS / FAIL
### Local stats: PASS / FAIL (<counts seen>)
### Autocomplete ⌘⇧A (M5)
- ghost appeared: Y/N (<ghost text>); Tab accepted: Y/N (<final text>);
  Escape dismissed: Y/N; Tab passthrough (no ghost): Y/N;
  stale invalidation: Y/N; per-app skip: Y/N;
  ⌘⇧F + inline regression with autocomplete on: PASS / FAIL
### App matrix: Notes …, Mail …, Safari … (disagreements with matrix: …)
### Multi-display: PASS / FAIL (<notes>)
### Failures (with log excerpts)
```

**Rules for the tester:** never edit the text under test by hand between
steps; if a step fails twice in a row, move on and note it; do not "fix"
Polisher's code — report only.
