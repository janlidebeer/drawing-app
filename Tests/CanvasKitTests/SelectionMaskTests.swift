import XCTest
@testable import CanvasKit

final class SelectionMaskTests: XCTestCase {
    private func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> IntRect {
        IntRect(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    func testRectangleIsClippedToTheCanvas() {
        let m = SelectionMask.rectangle(width: 64, height: 64, rect: rect(-5, -5, 10, 10))
        XCTAssertEqual(m.bounds, rect(0, 0, 10, 10))
        XCTAssertEqual(m.value(x: 3, y: 3), 255)
        XCTAssertEqual(m.value(x: 10, y: 3), 0)
    }

    func testEllipseHasSoftEdgeAndTheRightArea() {
        let m = SelectionMask.ellipse(width: 64, height: 64, rect: rect(0, 0, 20, 20))
        XCTAssertEqual(m.value(x: 10, y: 10), 255)
        XCTAssertEqual(m.value(x: 0, y: 0), 0)
        let area = m.data.reduce(0) { $0 + Int($1) } / 255
        XCTAssertTrue(area > 300 && area < 330, "area was \(area)")
    }

    func testEmptyAndInvert() {
        let none = SelectionMask.none(width: 16, height: 16)
        XCTAssertTrue(none.isEmpty)
        XCTAssertFalse(none.inverted().isEmpty)
        let m = SelectionMask.rectangle(width: 16, height: 16, rect: rect(2, 2, 6, 6))
        XCTAssertEqual(m.inverted().inverted(), m)
        XCTAssertEqual(m.inverted().value(x: 3, y: 3), 0)
        XCTAssertEqual(m.inverted().value(x: 0, y: 0), 255)
    }

    func testAddAndSubtract() {
        let a = SelectionMask.rectangle(width: 32, height: 32, rect: rect(0, 0, 10, 10))
        let b = SelectionMask.rectangle(width: 32, height: 32, rect: rect(5, 0, 15, 10))
        XCTAssertEqual(a.combined(with: b, mode: .add).bounds, rect(0, 0, 15, 10))
        let cut = a.combined(with: b, mode: .subtract)
        XCTAssertEqual(cut.value(x: 2, y: 5), 255)
        XCTAssertEqual(cut.value(x: 7, y: 5), 0)
        XCTAssertEqual(a.combined(with: b, mode: .replace), b)
    }

    func testTranslateDropsWhatLeavesTheCanvas() {
        let m = SelectionMask.rectangle(width: 32, height: 32, rect: rect(0, 0, 10, 10))
        XCTAssertEqual(m.translated(dx: 5, dy: 0).bounds, rect(5, 0, 15, 10))
        XCTAssertEqual(m.translated(dx: -5, dy: 0).bounds, rect(0, 0, 5, 10))
        XCTAssertTrue(m.translated(dx: 100, dy: 0).isEmpty)
    }

    // Fill

    func testFillStaysInsideTheSelection() {
        let s = TileStore(width: 64, height: 64)
        let m = SelectionMask.rectangle(width: 64, height: 64, rect: rect(10, 10, 30, 30))
        let r = FloodFill.fill(layer: s, x: 15, y: 15, color: (255, 0, 0), tolerance: 0, mask: m)
        XCTAssertEqual(r?.pixelCount, 400)
        XCTAssertEqual(s.pixel(x: 15, y: 15).a, 255)
        XCTAssertEqual(s.pixel(x: 5, y: 5).a, 0)
        XCTAssertEqual(s.pixel(x: 35, y: 35).a, 0)
        XCTAssertEqual(s.pixel(x: 10, y: 10).a, 255)
        XCTAssertEqual(s.pixel(x: 30, y: 30).a, 0)
    }

    func testFillClickedOutsideTheSelectionDoesNothing() {
        let s = TileStore(width: 64, height: 64)
        let m = SelectionMask.rectangle(width: 64, height: 64, rect: rect(10, 10, 30, 30))
        XCTAssertNil(FloodFill.fill(layer: s, x: 50, y: 50, color: (255, 0, 0), tolerance: 0, mask: m))
        XCTAssertTrue(s.snapshot().isEmpty)
    }

    func testFillWithoutSelectionFillsEverything() {
        let s = TileStore(width: 64, height: 64)
        let r = FloodFill.fill(layer: s, x: 5, y: 5, color: (255, 0, 0), tolerance: 0)
        XCTAssertEqual(r?.pixelCount, 64 * 64)
        let none = TileStore(width: 64, height: 64)
        let r2 = FloodFill.fill(layer: none, x: 5, y: 5, color: (255, 0, 0), tolerance: 0, mask: nil)
        XCTAssertEqual(r2?.pixelCount, 64 * 64)
    }

    func testFillInsideSelectionCanBeUndone() {
        let s = TileStore(width: 64, height: 64)
        let m = SelectionMask.rectangle(width: 64, height: 64, rect: rect(10, 10, 30, 30))
        let history = UndoHistory()
        let r = FloodFill.fill(layer: s, x: 15, y: 15, color: (255, 0, 0), tolerance: 0, mask: m)!
        history.record(before: r.before)
        XCTAssertFalse(s.snapshot().isEmpty)
        history.undo(on: s)
        XCTAssertTrue(s.snapshot().isEmpty)
        history.redo(on: s)
        XCTAssertEqual(s.pixel(x: 15, y: 15).a, 255)
    }
}
