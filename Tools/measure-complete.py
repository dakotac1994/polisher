#!/usr/bin/env python3
"""Measure completion latency for the M5 autocomplete engine path.
Run on the Mac with the local model up:
    ./Tools/run-gemma-local.sh   # if the server isn't already running
    python3 Tools/measure-complete.py
"""
import json
import sys
import time
import urllib.request

BASE = "http://localhost:8080/v1"
SYSTEM = (
    "Continue the user's text with the next few words, as they would most "
    "likely write them. Match their language, tone, and style. Return ONLY "
    "the continuation — no quotes, no commentary. Stop at a natural phrase "
    "boundary, at most about eight words."
)
PREFIXES = [
    "The quick brown fox jumps over the lazy",
    "In conclusion, the data shows that",
    "I went to the store to buy some",
]


def complete(prefix: str):
    body = json.dumps({
        "model": "gemma-4-local",
        "temperature": 0,
        "max_tokens": 32,
        "reasoning_effort": "none",
        "messages": [
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": prefix},
        ],
    }).encode()
    req = urllib.request.Request(
        BASE + "/chat/completions", data=body,
        headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=120) as r:
        data = json.load(r)
    dt = time.time() - t0
    text = data["choices"][0]["message"]["content"].strip().split("\n")[0]
    if len(text) > 60:
        text = text[:60]
    return dt, text


def main() -> int:
    try:
        complete(PREFIXES[0])  # warmup (uncached load on first call)
    except Exception as e:  # noqa: BLE001
        print(f"ERROR: cannot reach {BASE}: {e}")
        print("Start the model first: ./Tools/run-gemma-local.sh")
        return 1
    times = []
    for p in PREFIXES * 2:
        dt, text = complete(p)
        times.append(dt)
        print(f"{dt * 1000:6.0f}ms :: {text!r}")
    times.sort()
    median = times[len(times) // 2]
    print(f"median {median * 1000:.0f}ms over {len(times)} completions")
    print("COPY-PASTE SUMMARY: "
          f"median {median * 1000:.0f}ms "
          f"(target <1000ms for live autocomplete)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
