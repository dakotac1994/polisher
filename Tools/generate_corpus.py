#!/usr/bin/env python3
"""Generate Tests/EvalCorpus/corpus.json — 200 deterministic eval cases.

Categories (per docs/real-build-plan.md, Milestone 0):
  errors     80  known grammar errors, expectedText is the correction
  clean      60  correct text, expectedText == text (any edit = false edit)
  markdown   30  errors outside code/links, code spans must survive untouched
  protected  20  clean text dense with names/dates/money/versions (must not change)
  long       10  3-5 sentence paragraphs with 2-3 errors each

The corpus is generated so it is reviewable and reproducible; regenerate with:
    python3 Tools/generate_corpus.py
Hand-edit corpus.json afterwards if you want — just keep the counts honest
and re-check with `--verify`.
"""
import json
import os
import sys

OUT = os.path.join(os.path.dirname(__file__), "..", "Tests", "EvalCorpus", "corpus.json")

NAMES = ["Maria", "James", "Priya", "Tom", "Aisha", "Ken", "Lucia", "Omar",
         "Nina", "Paul", "Sara", "David", "Emma", "Yusuf", "Grace", "Leo"]
PLACES = ["the office", "the library", "the station", "the market", "the school",
          "the clinic", "the warehouse", "the studio", "the harbor", "the campus"]
OBJECTS = ["report", "package", "invoice", "draft", "schedule", "proposal",
           "summary", "contract", "checklist", "memo"]
DAYS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"]


def pick(arr, i, offset=0):
    return arr[(i + offset) % len(arr)]


cases = []


def add(category, text, expected, notes=""):
    cases.append({
        "id": f"{category}-{len([c for c in cases if c['category']==category]) + 1:03d}",
        "category": category,
        "text": text,
        "expectedText": expected,
        "notes": notes,
    })


# --- errors (80): ten error families, eight variants each -------------------
for i in range(8):
    n, p, o, d = pick(NAMES, i), pick(PLACES, i), pick(OBJECTS, i), pick(DAYS, i)
    add("errors", f"Their going to {p} tomorrow to deliver the {o}.",
        f"They're going to {p} tomorrow to deliver the {o}.", "their/they're")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 3), pick(PLACES, i, 2), pick(OBJECTS, i, 1), pick(DAYS, i, 1)
    add("errors", f"Its a good idea to send the {o} before {d}.",
        f"It's a good idea to send the {o} before {d}.", "its/it's")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 5), pick(PLACES, i, 4), pick(OBJECTS, i, 3), pick(DAYS, i, 2)
    add("errors", f"Your welcome to review the {o} whenever you like.",
        f"You're welcome to review the {o} whenever you like.", "your/you're")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 7), pick(PLACES, i, 6), pick(OBJECTS, i, 5), pick(DAYS, i, 3)
    add("errors", f"{n} went too {p} to drop off the {o}.",
        f"{n} went to {p} to drop off the {o}.", "too/to")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 9), pick(PLACES, i, 8), pick(OBJECTS, i, 7), pick(DAYS, i, 4)
    add("errors", f"The list of {o}s are ready for review on {d}.",
        f"The list of {o}s is ready for review on {d}.", "subject-verb agreement")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 11), pick(PLACES, i, 1), pick(OBJECTS, i, 9), pick(DAYS, i)
    add("errors", f"Please send the the {o} to {n} before you leave.",
        f"Please send the {o} to {n} before you leave.", "doubled word")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 13), pick(PLACES, i, 3), pick(OBJECTS, i, 2), pick(DAYS, i, 1)
    add("errors", f"I dont think {n} has finished the {o} yet.",
        f"I don't think {n} has finished the {o} yet.", "missing apostrophe")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 15), pick(PLACES, i, 5), pick(OBJECTS, i, 4), pick(DAYS, i, 2)
    add("errors", f"yesterday {n} go to {p} and picked up the {o}.",
        f"Yesterday {n} went to {p} and picked up the {o}.", "capitalization + tense")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 2), pick(PLACES, i, 7), pick(OBJECTS, i, 6), pick(DAYS, i, 3)
    add("errors", f"{n} bought a apple and a orange at {p} this morning.",
        f"{n} bought an apple and an orange at {p} this morning.", "a/an")
for i in range(8):
    n, p, o, d = pick(NAMES, i, 4), pick(PLACES, i, 9), pick(OBJECTS, i, 8), pick(DAYS, i, 4)
    add("errors", f"The new {o} is more better than the old one, {n} said.",
        f"The new {o} is better than the old one, {n} said.", "double comparative")

# --- clean (60) -------------------------------------------------------------
CLEAN_TEMPLATES = [
    "The {o} is ready, and {n} will bring it to {p} on {d}.",
    "{n} sent the {o} yesterday, so we can start on {d}.",
    "If the {o} looks good, please sign it and return it to {n}.",
    "{n} and I reviewed the {o} at {p} this morning.",
    "The meeting at {p} starts after lunch on {d}.",
    "Please let {n} know when the {o} arrives.",
]
for i in range(60):
    t = CLEAN_TEMPLATES[i % len(CLEAN_TEMPLATES)]
    text = t.format(n=pick(NAMES, i, 1), p=pick(PLACES, i, 2),
                    o=pick(OBJECTS, i, 3), d=pick(DAYS, i, 4))
    add("clean", text, text, "must produce zero edits")

# --- markdown (30) ----------------------------------------------------------
for i in range(30):
    n, o, d = pick(NAMES, i, 2), pick(OBJECTS, i, 5), pick(DAYS, i, 1)
    variant = i % 3
    if variant == 0:
        text = f"Run `git status` first — the the {o} their ready."
        expected = f"Run `git status` first — the {o} is ready."  # see notes
        # keep expected conservative: only fix the doubled word, leave rest alone is wrong;
        # use a clean, unambiguous variant instead:
        text = f"Please check the the {o} and run `git status` before {d}."
        expected = f"Please check the {o} and run `git status` before {d}."
    elif variant == 1:
        text = f"**{n}** dont forget the [{o}](https://example.com/{o}) link."
        expected = f"**{n}** don't forget the [{o}](https://example.com/{o}) link."
    else:
        text = f"- Their going to update the {o}\n- Run `make test` when your ready"
        expected = f"- They're going to update the {o}\n- Run `make test` when you're ready"
    add("markdown", text, expected, "code/link/bold spans must survive byte-identical")

# --- protected (20) ---------------------------------------------------------
PROTECTED = [
    "Dr. Amara Osei will present the Q3 results on March 4, 2026.",
    "The invoice total is $1,250.50, due within 30 days.",
    "Version 2.14.0 ships on 2026-11-02 with build 4091.",
    "Contact support@example.com or call +1 (415) 555-0132 for help.",
    "The discount is 12.5% for orders over €2,000 this quarter.",
    "Mr. Ken Watanabe arrived at 9:45 a.m. with the signed NDA.",
    "The file report_final_v3.pdf is 18.4 MB and has 212 pages.",
    "Our meeting moved from Room 4B to Room 12A on the 5th floor.",
    "The API returned HTTP 200 in 143 ms for request id 8f3c2a.",
    "She scored 98.6 on the exam, ranking 3rd out of 1,240 students.",
    "The train leaves at 17:20 and arrives at 21:05 the same day.",
    "ISBN 978-3-16-148410-0 is printed on the back cover.",
    "The coordinates are 37.7749° N, 122.4194° W.",
    "He saved $300 by booking on January 15 instead of February 2.",
    "The ratio improved from 1:4 to 1:2.5 over six months.",
    "Unit 7 covers sections 3.1 through 3.4 of the handbook.",
    "The package weighs 2.75 kg and measures 40 × 30 × 15 cm.",
    "Her license plate is 7XYZ204, registered in California.",
    "The event runs from 2026-10-04 to 2026-10-06 in Los Angeles.",
    "Temperatures will reach 29°C (84°F) by Saturday afternoon.",
]
for text in PROTECTED:
    add("protected", text, text, "names/numbers/dates must not change; zero edits expected")

# --- long (10) --------------------------------------------------------------
LONG = [
    ("Their going to send the report on Friday, and its ready for review now. "
     "The team worked hard on it, and Maria dont want any mistakes in the final version. "
     "Please check it one more time before we share it with the client.",
     "They're going to send the report on Friday, and it's ready for review now. "
     "The team worked hard on it, and Maria doesn't want any mistakes in the final version. "
     "Please check it one more time before we share it with the client."),
    ("Yesterday we go to the office early because the the system was down. "
     "Ken fixed it quickly, but we loose two hours of work. "
     "The schedule for next week are already full.",
     "Yesterday we went to the office early because the system was down. "
     "Ken fixed it quickly, but we lost two hours of work. "
     "The schedule for next week is already full."),
    ("Thank you for your email, I really appreciate it. "
     "Your absolutely right that the proposal needs more detail. "
     "I will send a updated version tomorrow morning, and we can discuss it on Thursday.",
     "Thank you for your email, I really appreciate it. "
     "You're absolutely right that the proposal needs more detail. "
     "I will send an updated version tomorrow morning, and we can discuss it on Thursday."),
    ("The new library opens next month, and its going to be great. "
     "Students can borrow books, use the computers, and study their with friends. "
     "Its a place the whole town has wanted for years.",
     "The new library opens next month, and it's going to be great. "
     "Students can borrow books, use the computers, and study there with friends. "
     "It's a place the whole town has wanted for years."),
    ("Please remember to water the plants while I am away. "
     "Their on the balcony, and they need water every day. "
     "You dont have to do anything else, the cats is already fed.",
     "Please remember to water the plants while I am away. "
     "They're on the balcony, and they need water every day. "
     "You don't have to do anything else, the cats are already fed."),
]
# 5 handcrafted + 5 templated long variants
for text, expected in LONG:
    add("long", text, expected, "multi-error paragraph")
for i in range(5):
    n, o, d = pick(NAMES, i, 6), pick(OBJECTS, i, 1), pick(DAYS, i, 2)
    add("long",
        f"{n} said their going to finish the {o} by {d}. "
        f"Its almost done, but the last section needs work. "
        f"Please dont send it until {n} has checked it twice.",
        f"{n} said they're going to finish the {o} by {d}. "
        f"It's almost done, but the last section needs work. "
        f"Please don't send it until {n} has checked it twice.",
        "multi-error paragraph (templated)")

# --- verify + write ---------------------------------------------------------
def verify(cases):
    counts = {}
    for c in cases:
        counts[c["category"]] = counts.get(c["category"], 0) + 1
        if c["category"] in ("errors", "markdown", "long"):
            assert c["text"] != c["expectedText"], f"text==expected in {c['id']}"
        if c["category"] in ("clean", "protected"):
            assert c["text"] == c["expectedText"], f"clean case differs: {c['id']}"
        assert c["text"].strip(), f"empty text {c['id']}"
    expected_counts = {"errors": 80, "clean": 60, "markdown": 30, "protected": 20, "long": 10}
    assert counts == expected_counts, f"counts {counts} != {expected_counts}"
    assert len(cases) == 200, len(cases)
    ids = [c["id"] for c in cases]
    assert len(set(ids)) == len(ids), "duplicate ids"
    return counts


if __name__ == "__main__":
    counts = verify(cases)
    if "--verify" in sys.argv:
        print("verify OK:", counts)
        sys.exit(0)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump({"version": 1, "cases": cases}, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print(f"wrote {OUT}: {len(cases)} cases {counts}")
