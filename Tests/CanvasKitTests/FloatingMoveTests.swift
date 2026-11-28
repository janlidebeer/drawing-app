import XCTest
@testable import CanvasKit

final class FloatingMoveTests: XCTestCase {
    private func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> IntRect { IntRect(x0: x0, y0: y0, x1: x1, y1: y1) }

    private func block(_ s: TileStore, _ r: IntRect, _ c: (UInt8, UInt8, UInt8)) {
        for y in r.y0..<r.y1 { for x in r.x0..<r.x1 { s.setPixel(x: x, y: y, r: c.0, g: c.1, b: c.2, a: 255) } }
    }

    /// Red block at 10..30 square, blue block at 60..80 square, on a 128 square layer.
    private func makeLayer() -> TileStore {
        let s = TileStore(width: 128, height: 128)
        block(s, rect(10, 10, 30, 30), (255, 0, 0))
        block(s, rect(60, 10, 80, 30), (0, 0, 255))
        return s
    }

    private let box = SelectionMask.rectangle(width: 128, height: 128, rect: IntRect(x0: 10, y0: 10, x1: 30, y1: 30))

    func testMovesOnlySelectedPixels() {
        let s = makeLayer()
        let m = FloatingMove(layer: s, mask: box)!
        m.move(dx: 0, dy: 50)
        XCTAssertEqual(s.pixel(x: 20, y: 70).r, 255)
        XCTAssertEqual(s.pixel(x: 20, y: 20).a, 0, "the old place is empty")
        XCTAssertEqual(s.pixel(x: 70, y: 20).b, 255, "the other block did not move")
    }

    func testLiftedPixelsCoverWhatTheyPassOverAndLeaveItUnharmed() {
        let s = makeLayer()
        let m = FloatingMove(layer: s, mask: box)!
        m.move(dx: 50, dy: 0)
        XCTAssertEqual(s.pixel(x: 70, y: 20).r, 255, "red now sits on the blue block")
        XCTAssertEqual(s.pixel(x: 70, y: 20).b, 0)
        m.move(dx: 100, dy: 0)
        XCTAssertEqual(s.pixel(x: 70, y: 20).b, 255, "the blue block is back as it was")
        XCTAssertEqual(s.pixel(x: 70, y: 20).r, 0)
        XCTAssertEqual(s.pixel(x: 115, y: 20).r, 255)
    }

    func testReturningToTheStartRestoresTheLayerExactly() {
        let s = makeLayer()
        let before = s.snapshot()
        let m = FloatingMove(layer: s, mask: box)!
        m.move(dx: 33, dy: 17)
        XCTAssertNotEqual(s.snapshot(), before)
        m.move(dx: 0, dy: 0)
        XCTAssertEqual(s.snapshot(), before)
    }

    func testPixelsStayLiftedWhileOffTheCanvasAndComeBack() {
        let s = makeLayer()
        let m = FloatingMove(layer: s, mask: box)!
        m.move(dx: 400, dy: 0)
        XCTAssertEqual(s.pixel(x: 20, y: 20).a, 0)
        XCTAssertEqual(s.pixel(x: 70, y: 20).b, 255)
        m.move(dx: 40, dy: 0)
        XCTAssertEqual(s.pixel(x: 50, y: 20).r, 255)
        XCTAssertEqual(s.pixel(x: 59, y: 29).r, 255)
    }

    func testEndRecordsOneUndoStepThatRestoresTheLayer() {
        let s = makeLayer()
        let before = s.snapshot()
        let history = UndoHistory()
        let m = FloatingMove(layer: s, mask: box)!
        m.move(dx: 10, dy: 0)
        m.move(dx: 25, dy: 5)
        m.move(dx: 40, dy: 60)
        let moved = s.snapshot()
        XCTAssertFalse(m.end(history: history).isEmpty)
        XCTAssertEqual(history.undoCount, 1)
        history.undo(on: s)
        XCTAssertEqual(s.snapshot(), before)
        history.redo(on: s)
        XCTAssertEqual(s.snapshot(), moved)
    }

    func testEndAtTheStartLeavesNoUndoStep() {
        let s = makeLayer()
        let history = UndoHistory()
        let m = FloatingMove(layer: s, mask: box)!
        m.move(dx: 20, dy: 0)
        m.move(dx: 0, dy: 0)
        XCTAssertTrue(m.end(history: history).isEmpty)
        XCTAssertFalse(history.canUndo)
    }

    func testCancelPutsEverythingBack() {
        let s = makeLayer()
        let before = s.snapshot()
        let history = UndoHistory()
        let m = FloatingMove(layer: s, mask: box)!
        m.move(dx: 50, dy: 40)
        m.cancel()
        XCTAssertEqual(s.snapshot(), before)
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(m.offset.dx, 0)
    }

    func testWithoutASelectionTheWholeLayerMoves() {
        let s = makeLayer()
        let m = FloatingMove(layer: s, mask: nil)!
        m.move(dx: 0, dy: 40)
        XCTAssertEqual(s.pixel(x: 20, y: 60).r, 255)
        XCTAssertEqual(s.pixel(x: 70, y: 60).b, 255)
        XCTAssertEqual(s.pixel(x: 20, y: 20).a, 0)
        XCTAssertEqual(s.pixel(x: 70, y: 20).a, 0)
    }

    func testNothingToMove() {
        XCTAssertNil(FloatingMove(layer: TileStore(width: 64, height: 64), mask: nil))
        let s = makeLayer()
        let empty = SelectionMask.rectangle(width: 128, height: 128, rect: IntRect(x0: 90, y0: 90, x1: 120, y1: 120))
        XCTAssertNil(FloatingMove(layer: s, mask: empty), "the selection holds no colour")
        XCTAssertEqual(s.snapshot(), makeLayer().snapshot())
    }

    func testSoftEdgedSelectionSplitsEdgePixels() {
        let s = makeLayer()
        let ellipse = SelectionMask.ellipse(width: 128, height: 128, rect: IntRect(x0: 10, y0: 10, x1: 30, y1: 30))
        let m = FloatingMove(layer: s, mask: ellipse)!
        m.move(dx: 0, dy: 60)
        XCTAssertEqual(s.pixel(x: 10, y: 10).a, 255, "a corner outside the ellipse stays")
        XCTAssertEqual(s.pixel(x: 20, y: 20).a, 0, "the middle moved")
        XCTAssertEqual(s.pixel(x: 20, y: 80).r, 255)
        XCTAssertEqual(s.pixel(x: 10, y: 70).a, 0, "the corner of the box did not move")
    }

    func testMoveCrossingTileBoundaries() {
        let s = TileStore(width: 600, height: 600)
        block(s, rect(240, 240, 270, 270), (0, 255, 0))
        let sel = SelectionMask.rectangle(width: 600, height: 600, rect: rect(240, 240, 270, 270))
        let before = s.snapshot()
        let m = FloatingMove(layer: s, mask: sel)!
        m.move(dx: 300, dy: 290)
        XCTAssertEqual(s.pixel(x: 555, y: 535).g, 255)
        XCTAssertEqual(s.pixel(x: 255, y: 255).a, 0)
        m.move(dx: 0, dy: 0)
        XCTAssertEqual(s.snapshot(), before)
    }

    // Selection kept in undo

    func testCompactSelectionRoundTrip() {
        let e = SelectionMask.ellipse(width: 300, height: 200, rect: IntRect(x0: 20, y0: 30, x1: 90, y1: 120))
        XCTAssertEqual(CompactSelection(e).expanded(), e)
        XCTAssertLessThan(CompactSelection(e).data.count, 300 * 200 / 4)
        let none = SelectionMask.none(width: 300, height: 200)
        XCTAssertEqual(CompactSelection(none).expanded(), none)
        let all = SelectionMask.all(width: 40, height: 40)
        XCTAssertEqual(CompactSelection(all).expanded(), all)
    }
}
