# Polisher

A **local-first** macOS writing assistant: grammar and fluency suggestions
inside the apps you already write in, with all processing on your own Mac.
No account, no licensing, no telemetry, and your text never leaves the machine.

- **Floating Editor** (⌘⇧E): check or rewrite selected text from any app, then paste it back.
- **Fix in Place** (⌘⇧F): correct a selection right where it sits, with safety checks before and after writing.
- **Inline suggestions** (⌘⇧I, card on ⌘⇧J): wavy underlines and a suggestion card in apps that support Accessibility.
- **Engines**: embedded llama.cpp (Metal) running a local Gemma 4 model, a local
  OpenAI-compatible server (llama-server, Ollama, LM Studio), or Apple Foundation Models on macOS 26.

> **Status:** usable and actively developed. The latest release is
> [v1.2.0](https://github.com/dakotac1994/polisher/releases/latest), which runs the
> llama.cpp engine inside the app (no separate server). Builds are ad-hoc or
> self-signed, not notarized. App support varies; see
> [docs/app-compat-matrix.md](docs/app-compat-matrix.md).

## Requirements

- macOS 14 or later (Apple Foundation Models engine needs macOS 26 with Apple Intelligence enabled)
- Apple Silicon recommended for the embedded Metal engine
- To build from source: Xcode 16 or later (Swift 6; the test suite uses swift-testing)
- A local model: a Gemma 4 GGUF already in `~/.cache/huggingface/hub`, or a running
  local server. Polisher never downloads a model for you.

## Install

Download `Polisher.dmg` or `Polisher.app.zip` from
[Releases](https://github.com/dakotac1994/polisher/releases). On first launch,
right-click the app and choose **Open**, then grant **Accessibility** in
System Settings → Privacy & Security → Accessibility.

## Build from source

```bash
git clone https://github.com/dakotac1994/polisher.git
cd polisher
swift build                 # SwiftPM fetches the pinned llama.cpp XCFramework itself
bash Tools/test.sh          # unit tests
./Scripts/bundle.sh         # release build -> build/Polisher.app (+ zip)
open build/Polisher.app
```

To link a llama.cpp built from source instead of the pinned prebuilt release, run
`./Scripts/build-llama-xcframework.sh --from-source` and build with
`POLISHER_LLAMA_LOCAL=1` (details in `Package.swift` and
[docs/m6-embedded-llamacpp-plan.md](docs/m6-embedded-llamacpp-plan.md)).

## License

[MIT](LICENSE). Contributions are welcome via pull request.

## Inline suggestions (new in v0.4)

1. Toggle **Inline Suggestions (⌘⇧I)** in the menu (state persists).
2. Type in any app. 0.8 s after you stop typing, Polisher checks the
   paragraph around the caret and draws wavy underlines beneath each
   suggested correction (underlines are click-through and cosmetic).
3. Press **⌘⇧J** to open the suggestion card: each row shows
   `original → replacement` with its own **Apply** and **Why?** buttons,
   plus **Apply All** and **Dismiss**. Applying re-validates the live text
   first and verifies the write; the card refreshes as fixes land.
4. Underlines hide the moment focus changes, the window moves, or the
   text changes — they're recomputed on the next typing pause.

## v1.0 polish

- **Dictionary** (Settings): words Polisher must never edit, even if they
  look wrong. Appended to the grammar prompt for every check.
- **Per-app instructions** (Settings): extra instructions keyed by app
  bundle ID, combined with your global custom instruction.
- **Why?** buttons on the suggestion card: one-tap, one-or-two-sentence
  explanation of the rule behind a fix (a separate lazy engine call).
- **Local stats** (Settings): checks run, fixes applied, suggestions
  dismissed — counts only, never your text. Nothing leaves the Mac.
- **First-run onboarding**: Accessibility → local model → try-it, shown
  once (re-openable from the menu).
- **App compatibility matrix** (`docs/app-compat-matrix.md`): what's
  proven where, from the v0.4 local-agent test report.

## Fix in Place (new in v0.3)

1. In any app, select text and press **⌘⇧F**.
2. A small HUD reports progress; corrections are applied **directly to
   your selection** — no editor window. "No issues found ✓" means the
   text was already clean.
3. Safety: Polisher re-reads the live text before writing and verifies
   after. If the text changed, or the app refuses the write, it changes
   NOTHING and tells you.
4. Zero setup: if a Gemma 4 GGUF is already in `~/.cache/huggingface/hub`
   and llama-server isn't running, ⌘⇧F starts it automatically with that
   model. Nothing is ever downloaded.

## Use the Floating Editor

1. Build/launch the app (below). It lives in the menu bar as **✦ Polisher**.
2. Grant **Accessibility** (System Settings → Privacy & Security → Accessibility).
3. In any app, select text and press **⌘⇧E** (selection captured via AX, or
   clipboard fallback). Or open the editor and type/paste text yourself.
4. **Check** → suggestions appear as `original → replacement` rows;
   **Apply** the ones you want, or **Apply All**. **Rewrite** applies a
   preset (Professional, Friendly, Concise, Clear, Confident, Simpler,
   Expand) to the whole text. **Paste Back** returns the text to the app
   you came from; **Copy** puts it on the clipboard.
5. **Settings…** (menu bar) chooses the engine:
   - **Local server** — llama-server / Gemma 4 (`localhost:8080/v1`,
     model `gemma-4-local`; start it with `./Tools/run-gemma-local.sh`),
     Ollama (`localhost:11434/v1`), or LM Studio (1234) — **default**
   - **Apple Foundation Models** — built into macOS 26, zero download
     (requires Apple Intelligence enabled)

Engine decision: `docs/engine-decision.md` — embedded llama.cpp + Gemma 4
is the long-term product engine; both current engines stay behind the
same protocol.

## Run the Phase 0 spike (still available)

The probe that answers, per host app: can we read its text, get selection
bounds, and write a correction back safely?

Working name: Polisher. Plan: `../refine-clone-plan/PLAN.md` (in the Muse
workspace; key decisions — personal tool, local-first, Swift native — are
baked into this repo).

## Run the spike

Requirements: macOS 14+, Xcode / Swift toolchain (or grab the CI artifact).

```bash
./Scripts/bundle.sh        # builds build/Polisher.app (ad-hoc signed)
open build/Polisher.app    # first launch: right-click > Open
```

1. Grant **Accessibility**: System Settings → Privacy & Security →
   Accessibility → enable Polisher. (The app prompts and opens the pane.)
2. Polisher lives in the menu bar as **✦ Polisher** — no Dock icon.
3. Switch to a target app (TextEdit first), type throwaway text, select it.

| Hotkey | What it does |
|---|---|
| ⌘⇧P | Probe focused element: logs role, value length/preview, selection, bounds, settable flags |
| ⌘⇧O | Draw a red box at the selection bounds for 2.5 s — does it outline your selection exactly? |
| ⌘⇧U | Write test: UPPERCASES the selection, verifies by reading back. **Throwaway text only.** |
| ⌘⇧L | Show the log window |

Logs: `~/Library/Logs/Polisher/probe.log` (human) and `probe.jsonl`
(one `ProbeResult` per line — text previews truncated, full documents are
never logged).

## Then record results

Work through [docs/test-checklist.md](docs/test-checklist.md) app by app
(TextEdit, Notes, Mail, Safari, Chrome, Slack, Word, …) and fill in
[docs/app-compat-matrix.md](docs/app-compat-matrix.md). That matrix decides
which apps get inline suggestions in Phase 3 and which get the
Floating-Editor fallback.

## Roadmap (from the plan)

- **Phase 0 (this):** AX spike + compat matrix
- **Phase 1:** Floating Editor with a local model (local-first: MLX, one
  small model; BYOK optional later)
- **Phase 2:** Hotkey fix-in-place via clipboard fallback
- **Phase 3:** Inline underlines + suggestion cards in the apps that pass
- **Phase 4+:** breadth, snippets, translate/TTS, polish

## Layout

```
Sources/PolisherCore/   pure helpers (ranges, coord flip, AX error names) + tests
Sources/Polisher/       menu-bar app: AX observer/probe, overlay, hotkeys, logger
Scripts/bundle.sh       SwiftPM release build -> Polisher.app (+ zip)
docs/                   test checklist + app-compat matrix
.github/workflows/      macos-14 CI: build, test, bundle, upload artifact
```

Private repo, personal tool. macOS-only code, so CI on `macos-14` is the
build check — nothing here compiles on Linux.
