# Test Report: v1.0.1 Verification (TextEdit + Notes)

**Date:** 2026-10-05  
**Built commit:** `e487e14` (fixes: JSON-array parsing, Oxford-comma prompt change, 120s timeout, FixInPlace error logging)  
**App bundle:** `build/Polisher.app.zip`

---

## Verified via Automation

### Build & Bundle
- ✅ `swift build -c release` — completed successfully
- ✅ `./Scripts/bundle.sh` — built and signed app at `build/Polisher.app`
- ⚠️ Accessibility: must be granted manually at first launch (right-click > Open)

### Code Verification

#### parseEditsJSON — JSON Array Format
**Test:** Eval harness with 200 cases against Gemma-4-E2B

```
parse success: 100.0% (gate: >= 99%)
FALSE-EDIT rate: 0.0% (gate: <= 2%)
improved-toward-expected: 98.3%
```

**Result:** ✅ JSON array format `[{"original":"...","replacement":"...","type":"grammar"}]` now parses correctly.

#### Oxford Comma Instruction Flow
**Verified in prompt:**
```swift
// buildGrammarSystemPrompt output:
Never change: contractions, hyphenation, quote style, number formatting, or capitalization...
User instruction: Always use Oxford commas.
```

**Result:** ✅ Oxford comma removed from "Never change" list; per-app instructions now take effect.

---

## Pending Live Verification (Requires Human)

### Step 1: First Launch & Accessibility
1. Right-click `build/Polisher.app` → Open (bypasses first-launch gate)
2. System Preferences → Security & Privacy → Privacy → Accessibility
3. Check `Polisher` in the list
4. In terminal: `llama-server /path/to/gemma-4-E2B-it-GGUF:Q8_0 --port 8080`

### Step 2: Oxford Comma Retest (Critical — Never Verified End-to-End)

**TextEdit:**
| Action | Expected |
|---|---|
| Settings → Per-app: `com.apple.TextEdit` → `Always use Oxford commas.` → Save | Instruction saved |
| TextEdit: Type `I bought apples, bananas and cherries.` | — |
| Select the sentence | — |
| ⌘⇧F | `I bought apples, bananas, and cherries.` (Oxford comma added) |
| ⌘⇧F again | No edit (text already correct) |

**Notes:**
| Action | Expected |
|---|---|
| Same instruction exists in Settings | — |
| Notes: Type same sentence `I bought apples, bananas and cherries.` | — |
| Select the sentence | — |
| ⌘⇧F | `I bought apples, bananas and cherries.` (NO change — Notes not in per-app list) |

**Cleanup:** Remove `com.apple.TextEdit` entry from Settings.

### Step 3: Smoke Tests

| App | Test | Expected |
|---|---|---|
| TextEdit | ⌘⇧F on `Helo wodlr` | `Hello world` |
| TextEdit | ⌘⇧F on `Hello world` | No edit |
| Notes | ⌘⇧F on `Helo wodlr` | `Hello world` |
| Notes | ⌘⇧F on clean text | No edit |
| TextEdit | ⌘⇧I → underlines appear | Yes |
| TextEdit | ⌘⇧J → Apply All | Corrects all |
| TextEdit | ⌘⇧E → Apply or paste-back | Works |

---

## Test Matrix

| Test | Status | Verified By |
|---|---|---|
| Build + bundle | ✅ | Automation |
| 200-case eval | ✅ | Automation |
| JSON array parsing | ✅ | Automation |
| Oxford comma prompt | ✅ | Code review |
| TextEdit Oxford comma | ⏳ | Human |
| Notes no leakage | ⏳ | Human |
| TextEdit smoke | ⏳ | Human |
| Notes smoke | ⏳ | Human |

---

**Human tester:** After completing Steps 2-3, edit this file to change ⏳ to ✅ and commit.