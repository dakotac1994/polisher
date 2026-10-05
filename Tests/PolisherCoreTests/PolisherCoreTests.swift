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
}
