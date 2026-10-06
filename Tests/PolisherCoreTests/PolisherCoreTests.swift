import XCTest
@testable import PolisherCore

final class PolisherCoreTests: XCTestCase {

    func testClampInsideBounds() {
        let r = ProbeRange(location: 5, length: 10).clamped(to: 100)
        XCTAssertEqual(r, ProbeRange(location: 5, length: 10))
    }

    func testClampOverflowingEnd() {
        let r = ProbeRange(location: 90, length: 50).clamped(to: 100)
        XCTAssertEqual(r, ProbeRange(location: 90, length: 10))
    }

    func testClampStaleLocationBeyondEnd() {
        // Host edited text after the range was captured: location is stale.
        let r = ProbeRange(location: 500, length: 20).clamped(to: 100)
        XCTAssertEqual(r, ProbeRange(location: 100, length: 0))
    }

    func testClampNegative() {
        let r = ProbeRange(location: -3, length: -5).clamped(to: 100)
        XCTAssertEqual(r, ProbeRange(location: 0, length: 0))
    }

    func testFlipRect() {
        // AX: 100pt from top on a 1000pt-tall display, 20pt tall.
        let ax = ProbeRect(x: 10, y: 100, width: 50, height: 20)
        let cocoa = ax.flippedForAppKit(primaryDisplayHeight: 1000)
        XCTAssertEqual(cocoa.y, 880)
        XCTAssertEqual(cocoa.x, 10)
        XCTAssertEqual(cocoa.height, 20)
    }

    func testPreviewCollapsesAndTruncates() {
        XCTAssertEqual(preview("a  b\n c"), "a b c")
        let long = String(repeating: "x", count: 500)
        XCTAssertTrue(preview(long).hasSuffix("…"))
        XCTAssertLessThanOrEqual(preview(long).count, 161)
    }

    func testAXErrorNames() {
        XCTAssertEqual(axErrorName(0), "success")
        XCTAssertEqual(axErrorName(-25205), "attributeUnsupported")
        XCTAssertEqual(axErrorName(-25213), "parameterizedAttributeUnsupported")
        XCTAssertEqual(axErrorName(-99999), "unknown(-99999)")
    }

    // MARK: Edits

    func testOccurrences() {
        XCTAssertEqual(occurrences(of: "the", in: "the cat and the dog").count, 2)
        XCTAssertEqual(occurrences(of: "xyz", in: "abc"), [])
        XCTAssertEqual(occurrences(of: "", in: "abc"), [])
    }

    func testAnchorAndApply() {
        let text = "Their going to the park tomorrow."
        let (edits, dropped) = anchorEdits(
            [AnchoredEdit(original: "Their", replacement: "They're")], in: text)
        XCTAssertTrue(dropped.isEmpty)
        XCTAssertEqual(applyEdits(edits, to: text), "They're going to the park tomorrow.")
    }

    func testAnchorRepeatedConsumesInOrder() {
        let text = "the dog chased the cat"
        let (edits, _) = anchorEdits([
            AnchoredEdit(original: "the", replacement: "The"),
            AnchoredEdit(original: "the", replacement: "a"),
        ], in: text)
        XCTAssertEqual(edits.count, 2)
        XCTAssertEqual(applyEdits(edits, to: text), "The dog chased a cat")
    }

    func testAnchorNotFoundDropped() {
        let (edits, dropped) = anchorEdits(
            [AnchoredEdit(original: "missing", replacement: "x")], in: "hello world")
        XCTAssertTrue(edits.isEmpty)
        XCTAssertEqual(dropped.count, 1)
    }

    func testSurroundingTextUnchanged() {
        // Corruption guardrail: bytes outside edited ranges must be identical.
        let text = "Please send the the report to Maria on Friday."
        let (edits, _) = anchorEdits(
            [AnchoredEdit(original: "the the", replacement: "the")], in: text)
        let applied = applyEdits(edits, to: text)
        XCTAssertEqual(applied, "Please send the report to Maria on Friday.")
    }

    func testChangeRatioGuard() {
        let text = "Short text."
        let edits = [SpanEdit(range: ProbeRange(location: 0, length: 10), replacement: "Completely different sentence here")]
        XCTAssertNil(applyEdits(edits, to: text))
    }

    func testShortSelectionWithDenseFixesPasses() {
        // Regression (M2 on-Mac test): "Hell, wordl" -> "Hello, world"
        // touches most of a 12-char selection but changes 3 characters.
        // The span-length change-ratio guard rejected it as "unsafe".
        let text = "Hell, wordl"
        let (edits, dropped) = anchorEdits([
            AnchoredEdit(original: "Hell", replacement: "Hello"),
            AnchoredEdit(original: "wordl", replacement: "world"),
        ], in: text)
        XCTAssertTrue(dropped.isEmpty, "unexpected drops: \(dropped)")
        XCTAssertEqual(applyEdits(edits, to: text), "Hello, world")
    }

    func testLevenshtein() {
        XCTAssertEqual(levenshtein("kitten", "sitting"), 3)
        XCTAssertEqual(levenshtein("", "abc"), 3)
        XCTAssertEqual(levenshtein("same", "same"), 0)
    }

    func testAnchorQuoteNormalizationFallback() {
        // Model returns straight quotes; text has typographic ones.
        let text = "Paul don\u{2019}t ship the weekly report on Fridays because the warehouse closes early."
        let (edits, dropped) = anchorEdits(
            [AnchoredEdit(original: "Paul dont", replacement: "Paul doesn't")], in: text)
        XCTAssertTrue(dropped.isEmpty, "unexpected drops: \(dropped)")
        XCTAssertEqual(applyEdits(edits, to: text), "Paul doesn't ship the weekly report on Fridays because the warehouse closes early.")
    }

    // MARK: Fix-in-place regressions (reported 2026-10-05)

    func testReportedSentenceMinimalEditsApplySafely() {
        // Aaron's report: "I must goes to home to eats emails." produced
        // either "No issues found" or the unsafe-change guard. The minimal
        // anchored corrections the prompt now asks for must anchor, pass
        // the Levenshtein change-ratio guard, and apply exactly.
        let text = "I must goes to home to eats emails."
        let raw = "{\"edits\":[{\"original\":\"must goes\",\"replacement\":\"must go\",\"type\":\"grammar\"},{\"original\":\"to eats\",\"replacement\":\"to eat\",\"type\":\"grammar\"}]}"
        let parsed = parseEditsJSON(raw)
        XCTAssertEqual(parsed?.count, 2)
        let (edits, dropped) = anchorEdits(parsed ?? [], in: text)
        XCTAssertTrue(dropped.isEmpty, "unexpected drops: \(dropped)")
        XCTAssertEqual(applyEdits(edits, to: text), "I must go to home to eat emails.")
    }

    func testReportedHeloWodlrLengthChangeApplies() {
        // Aaron's follow-up report (2026-10-05): "Helo wodlr" should
        // become "Hello world" — the correction grows the selection by
        // one character, the case the AX verifier originally mishandled.
        let text = "Helo wodlr"
        let (edits, dropped) = anchorEdits([
            AnchoredEdit(original: "Helo", replacement: "Hello"),
            AnchoredEdit(original: "wodlr", replacement: "world"),
        ], in: text)
        XCTAssertTrue(dropped.isEmpty, "unexpected drops: \(dropped)")
        XCTAssertEqual(applyEdits(edits, to: text), "Hello world")
    }

    func testGrammarPromptNamesVerbFormErrors() {
        // Prompt regression guard: if this rule is edited out, the
        // reported missed-error family is likely to come back.
        XCTAssertTrue(grammarSystemPrompt.contains("must goes"))
        XCTAssertTrue(grammarSystemPrompt.contains("to eats"))
        XCTAssertTrue(grammarSystemPrompt.contains("subject-verb agreement"))
    }

    func testParseEditsJSONToleratesCodeFence() {
        let raw = "```json\n{\"edits\":[{\"original\":\"goes\",\"replacement\":\"go\",\"type\":\"grammar\"}]}\n```"
        let parsed = parseEditsJSON(raw)
        XCTAssertEqual(parsed, [AnchoredEdit(original: "goes", replacement: "go")])
    }

    func testSafeSubsetKeepsSmallFixAndDropsBroadRewrite() {
        // The model sometimes returns one over-broad full-sentence
        // rewrite alongside small safe fixes. The batch used to be
        // discarded wholesale ("Fixes looked unsafe"); the safe subset
        // must keep the small fix and never apply the broad one, even
        // though the two overlap.
        let text = "I must goes to home to eats emails."
        let (candidates, dropped) = anchorCandidateEdits([
            AnchoredEdit(
                original: text,
                replacement: "I need to go home and check my email right away."),
            AnchoredEdit(original: "eats", replacement: "eat"),
        ], in: text)
        XCTAssertTrue(dropped.isEmpty, "unexpected drops: \(dropped)")
        XCTAssertEqual(candidates.count, 2)

        let safe = safeEditSubset(candidates, in: text)
        XCTAssertEqual(safe.count, 1)
        XCTAssertEqual(safe.first?.replacement, "eat")
        XCTAssertEqual(applyEdits(safe, to: text), "I must goes to home to eat emails.")
    }

    func testSafeSubsetAppliesDenseLegitFixesWithinBudget() {
        // Companion to the broad-rewrite case: dense but genuinely small
        // corrections stay under the Levenshtein budget and all apply.
        let text = "I must goes to home to eats emails."
        let (candidates, _) = anchorCandidateEdits([
            AnchoredEdit(original: "must goes", replacement: "must go"),
            AnchoredEdit(original: "to eats", replacement: "to eat"),
        ], in: text)
        let safe = safeEditSubset(candidates, in: text)
        XCTAssertEqual(safe.count, 2)
        XCTAssertEqual(applyEdits(safe, to: text), "I must go to home to eat emails.")
    }

    // MARK: Inline (M3)

    func testParagraphRangeAroundCaret() {
        let text = "First line.\nSecond line with teh error.\nThird."
        let r = paragraphRange(in: text, caretLocation: 25)
        let chars = Array(text)
        XCTAssertEqual(String(chars[r.location..<(r.location + r.length)]), "Second line with teh error.")
    }

    func testParagraphRangeAtDocumentStartAndEnd() {
        let text = "One.\nTwo."
        let first = paragraphRange(in: text, caretLocation: 0)
        XCTAssertEqual(first.location, 0)
        XCTAssertEqual(first.length, 4)
        let last = paragraphRange(in: text, caretLocation: 8)
        let chars = Array(text)
        XCTAssertEqual(String(chars[last.location..<(last.location + last.length)]), "Two.")
    }

    func testParagraphRangeClampsCaret() {
        let text = "Hello"
        let r = paragraphRange(in: text, caretLocation: 99)
        XCTAssertEqual(r, ProbeRange(location: 0, length: 5))
        XCTAssertEqual(paragraphRange(in: "", caretLocation: 0), ProbeRange(location: 0, length: 0))
    }

    // MARK: Prompt builder (M4)

    func testPromptBuilderEmptyExtrasMatchesBasePrompt() {
        XCTAssertEqual(
            buildGrammarSystemPrompt(dictionary: [], customInstruction: ""),
            grammarSystemPrompt)
    }

    func testPromptBuilderIncludesDictionaryAndInstruction() {
        let prompt = buildGrammarSystemPrompt(
            dictionary: ["Polisher", " llama.cpp "],
            customInstruction: "Prefer American spelling.")
        XCTAssertTrue(prompt.contains("Polisher"))
        XCTAssertTrue(prompt.contains("llama.cpp"))
        XCTAssertTrue(prompt.contains("Never edit these words or phrases"))
        XCTAssertTrue(prompt.contains("Prefer American spelling."))
        // Base prompt still intact underneath.
        XCTAssertTrue(prompt.contains("subject-verb agreement"))
    }

    func testPromptBuilderInstructionAddsFewShotExamples() {
        // Few-shot examples are what make small models follow user
        // instructions (measured on Gemma 4 E2B); they must be present
        // iff an instruction is given, so the eval baseline is untouched.
        let withInstruction = buildGrammarSystemPrompt(dictionary: [], customInstruction: "Always use Oxford commas.")
        XCTAssertTrue(withInstruction.contains("bananas, and cherries"))
        XCTAssertTrue(withInstruction.contains("{\"edits\":[]}"))
        XCTAssertFalse(grammarSystemPrompt.contains("bananas, and cherries"))
    }
}
