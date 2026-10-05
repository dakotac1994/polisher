# Polisher

A **personal, local-first** macOS writing assistant in the Refine class:
grammar/fluency suggestions inside the apps you already write in, with all
processing on your own Mac. No account, no licensing, no telemetry.

> **Status: Phase 0 — AX spike.** This build is not the writing assistant
> yet. It is a probe that answers, per host app, the three questions the
> whole product depends on:
>
> 1. Can we **read** the focused element's text + selection via Accessibility?
> 2. Can we get **screen bounds** for a text range (needed to draw underlines)?
> 3. Can we **write** a correction back without corrupting surrounding text —
>    and where not, does the **clipboard fallback** work instead?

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
