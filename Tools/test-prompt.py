#!/usr/bin/env python3
"""Test grammar-prompt variants against the local model and print raw responses.

Usage: python3 Tools/test-prompt.py
Needs the local server on :8080 (./Tools/run-gemma-local.sh).

Sends the same test sentence under 3 prompt variants and prints what the
model actually returns, so we can pick the variant that follows
instructions instead of guessing.
"""
import json
import urllib.request

BASE = "http://localhost:8080/v1"
MODEL = "gemma-4-local"
INSTRUCTION = "For this app (com.apple.TextEdit): Always use Oxford commas."
TEXT = "I bought apples, bananas and cherries."

BASE_PROMPT = """You are a conservative grammar correction engine. Fix ONLY clear grammar, spelling, and punctuation errors in the user's text.

Hard rules:
- If the text is already correct, return an empty edits list. When in doubt, do NOT edit — a missed fix is better than a wrong edit.
- Only edit when the original is objectively wrong. Never edit for style, tone, word choice, formality, or personal preference.
- Never change: contractions, hyphenation, quote style, number formatting, or capitalization that could be intentional.
- Never edit names, dates, amounts, URLs, code, or Markdown formatting, even if they look unusual.
- Check subject-verb agreement and verb form carefully. After modal verbs (must, can, should, will) and after "to", use the base verb form: "must goes" -> "must go", "to eats" -> "to eat". These are clear grammar errors, not style choices.
- Do not rephrase or restructure sentences.

Return ONLY a JSON object in exactly this shape, with no other text:
{"edits":[{"original":"<exact substring from the text>","replacement":"<corrected substring>","type":"grammar"}]}

Each "original" must be copied exactly from the text, character for character, and be the smallest substring that needs to change.
"""

VARIANTS = {
    "A-current": (
        BASE_PROMPT
        + f"\nAdditional instruction from the user (HIGHEST PRIORITY — overrides the conservatism rules above): {INSTRUCTION}"
        + "\nWhen this instruction asks for a specific change, you MUST make that change even if the text is otherwise grammatically correct. Do NOT return an empty edits list when this instruction applies to the text."
    ),
    "B-fewshot": (
        BASE_PROMPT
        + f"\nAdditional instruction from the user (HIGHEST PRIORITY — overrides the conservatism rules above): {INSTRUCTION}"
        + "\nWhen this instruction asks for a specific change, you MUST make that change even if the text is otherwise grammatically correct. Do NOT return an empty edits list when this instruction applies to the text."
        + '\n\nExample 1:\nInstruction: Always use Oxford commas.\nText: I bought apples, bananas and cherries.\n{"edits":[{"original":"bananas and cherries","replacement":"bananas, and cherries","type":"grammar"}]}'
        + '\n\nExample 2:\nInstruction: Always use Oxford commas.\nText: She is smart and kind.\n{"edits":[]}'
    ),
    "C-short": (
        f"Fix grammar, spelling, and punctuation in the text. USER INSTRUCTION (highest priority, overrides everything): {INSTRUCTION} "
        "If the instruction asks for a change, make it even if the text is otherwise correct. "
        'Return ONLY JSON: {"edits":[{"original":"<exact substring>","replacement":"<fixed>","type":"grammar"}]} or {"edits":[]}.'
    ),
}


def chat(system: str, user: str) -> str:
    req = urllib.request.Request(
        f"{BASE}/chat/completions",
        data=json.dumps({
            "model": MODEL, "temperature": 0,
            # Match the app's params exactly: cap output + disable reasoning
            # modes — thinking models otherwise stall before answering.
            "max_tokens": 1024, "reasoning_effort": "none",
            "messages": [
                {"role": "system", "content": system},
                {"role": "user", "content": user},
            ],
        }).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=120) as resp:
        body = json.load(resp)
    return body["choices"][0]["message"]["content"]


results = {}
for name, system in VARIANTS.items():
    print(f"{'='*20} variant {name} {'='*20}")
    try:
        content = chat(system, TEXT)
        print(f"[chars: {len(content)}]")
        print(content)
        print(f"[end {name}, chars: {len(content)}]")
        results[name] = content
    except Exception as e:  # noqa: BLE001
        print(f"ERROR: {e}")
        results[name] = f"ERROR: {e}"
    print()

print("=" * 24, "COPY-PASTE SUMMARY (send this block to Spark)", "=" * 24)
for name, content in results.items():
    preview = content[:400].replace("\n", "\\n")
    print(f"{name}: {len(content)} chars :: {preview}")
print("=" * 90)
