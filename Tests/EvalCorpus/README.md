# Eval corpus

`corpus.json` — 200 cases for the Milestone 0 engine bake-off.

| Category | Count | Rule |
|---|---|---|
| errors | 80 | Fix the known errors; `expectedText` is the correction |
| clean | 60 | Correct already — **any edit is a false edit** |
| markdown | 30 | Fix prose; code spans, links, bold must survive byte-identical |
| protected | 20 | Names/dates/money/versions — zero edits expected |
| long | 10 | Multi-sentence paragraphs with 2–3 errors |

Regenerate or verify:

```bash
python3 Tools/generate_corpus.py           # rewrite corpus.json
python3 Tools/generate_corpus.py --verify  # counts + invariants only
```

Schema per case: `id`, `category`, `text`, `expectedText`, `notes`.
Scoring lives in `Sources/PolisherEval/`; results and the engine decision
go in `docs/engine-decision.md`.

## Regression set

`regression.json` — 7 cases pinning the failures reported on 2026-10-05
(modal/infinitive verb forms missed or blocked by the change-ratio guard,
dense typos in a short selection, clean/protected text that must stay
untouched). The XCTest suite covers the correction pipeline in CI; the
live-model check runs on Aaron's Mac against the local Gemma server:

```bash
Tools/run-gemma-local.sh &   # or any OpenAI-compatible server
Tools/run-regression.sh      # BASE_URL / MODEL overridable
```
