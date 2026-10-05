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
}
