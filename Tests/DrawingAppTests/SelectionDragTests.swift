import XCTest
import CanvasKit
@testable import DrawingApp

/// Dragging out a selection with the two selection tools, the way the canvas drives the document.
final class SelectionDragTests: XCTestCase {
    private func makeDoc() throws -> DrawingDocument {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).artpkg")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let preset = CanvasPreset(name: "test", width: 128, height: 128, dpi: 72)
        return try DrawingDocument.create(title: "T", preset: preset, at: url)
    }

    private func drag(_ d: DrawingDocument, _ tool: Tool, from a: Vec2, to b: Vec2, mode: SelectionCombine = .replace) {
        d.tool = tool
        d.beginSelectionDrag(at: a, mode: mode)
        d.updateSelectionDrag(to: Vec2((a.x + b.x) / 2, (a.y + b.y) / 2))
        d.updateSelectionDrag(to: b)
        d.endSelectionDrag()
    }

    private func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> IntRect {
        IntRect(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    // Rectangle

    func testRectangleDrag() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(20, 30), to: Vec2(60, 90))
        XCTAssertEqual(d.selection?.bounds, rect(20, 30, 60, 90))
        XCTAssertEqual(d.selection?.value(x: 30, y: 40), 255)
        XCTAssertEqual(d.selection?.value(x: 70, y: 40), 0)
    }

    func testRectangleDragInReverse() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(60, 90), to: Vec2(20, 30))
        XCTAssertEqual(d.selection?.bounds, rect(20, 30, 60, 90))
        let e = try makeDoc()
        drag(e, .selectRect, from: Vec2(60, 30), to: Vec2(20, 90))
        XCTAssertEqual(e.selection, d.selection)
    }

    func testRectangleDragBeyondTheCanvas() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(100, 100), to: Vec2(900, 900))
        XCTAssertEqual(d.selection?.bounds, rect(100, 100, 128, 128))
        drag(d, .selectRect, from: Vec2(-40, -40), to: Vec2(30, 30))
        XCTAssertEqual(d.selection?.bounds, rect(0, 0, 30, 30))
    }

    // Ellipse

    func testEllipseDragAndReverse() throws {
        let d = try makeDoc()
        drag(d, .selectEllipse, from: Vec2(20, 20), to: Vec2(100, 80))
        XCTAssertEqual(d.selection?.value(x: 60, y: 50), 255)
        XCTAssertEqual(d.selection?.value(x: 21, y: 21), 0, "a corner of the box is outside the ellipse")
        let e = try makeDoc()
        drag(e, .selectEllipse, from: Vec2(100, 80), to: Vec2(20, 20))
        XCTAssertEqual(e.selection, d.selection)
    }

    func testEllipseDragBeyondTheCanvasKeepsTheOnCanvasPart() throws {
        let d = try makeDoc()
        drag(d, .selectEllipse, from: Vec2(64, 64), to: Vec2(400, 400))
        // The ellipse is the real one (centre 232, radius 168), cut off by the canvas, not squashed to fit.
        let b = d.selection?.bounds
        XCTAssertEqual(b?.x1, 128)
        XCTAssertEqual(b?.y1, 128)
        XCTAssertEqual(d.selection?.value(x: 127, y: 127), 255)
        XCTAssertEqual(d.selection?.value(x: 66, y: 66), 0, "the box corner is outside the ellipse")
    }

    // Preview, cancel, click

    func testPreviewShowsWhileDraggingButNothingIsSelectedUntilRelease() throws {
        let d = try makeDoc()
        d.tool = .selectRect
        d.beginSelectionDrag(at: Vec2(10, 10))
        d.updateSelectionDrag(to: Vec2(50, 50))
        XCTAssertNotNil(d.selectionDrag)
        XCTAssertNil(d.selection)
        d.endSelectionDrag()
        XCTAssertNil(d.selectionDrag)
        XCTAssertNotNil(d.selection)
    }

    func testCancelKeepsThePreviousSelection() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(10, 10), to: Vec2(40, 40))
        let before = d.selection
        let version = d.selectionVersion
        d.tool = .selectEllipse
        d.beginSelectionDrag(at: Vec2(60, 60))
        d.updateSelectionDrag(to: Vec2(120, 120))
        d.cancelSelectionDrag()
        XCTAssertNil(d.selectionDrag)
        XCTAssertEqual(d.selection, before)
        XCTAssertEqual(d.selectionVersion, version)
        XCTAssertFalse(d.endSelectionDrag(), "nothing left to finish")
        XCTAssertEqual(d.selection, before)
    }

    func testCancelWithNoSelectionLeavesNoSelection() throws {
        let d = try makeDoc()
        d.tool = .selectRect
        d.beginSelectionDrag(at: Vec2(10, 10))
        d.updateSelectionDrag(to: Vec2(90, 90))
        d.cancelSelectionDrag()
        XCTAssertFalse(d.hasSelection)
    }

    func testClickWithASelectionToolClearsTheSelection() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(10, 10), to: Vec2(40, 40))
        d.tool = .selectRect
        d.beginSelectionDrag(at: Vec2(70, 70))
        XCTAssertTrue(d.endSelectionDrag(clickRadius: 3))
        XCTAssertFalse(d.hasSelection)
    }

    func testClickWhileAddingDoesNotClear() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(10, 10), to: Vec2(40, 40))
        d.tool = .selectRect
        d.beginSelectionDrag(at: Vec2(70, 70), mode: .add)
        XCTAssertFalse(d.endSelectionDrag(clickRadius: 3))
        XCTAssertTrue(d.hasSelection)
    }

    func testDragEntirelyOffTheCanvasChangesNothing() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(10, 10), to: Vec2(40, 40))
        let before = d.selection
        drag(d, .selectRect, from: Vec2(300, 300), to: Vec2(400, 400))
        XCTAssertEqual(d.selection, before)
    }

    func testAddAndSubtractByHand() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(0, 0), to: Vec2(40, 40))
        drag(d, .selectEllipse, from: Vec2(30, 0), to: Vec2(90, 40), mode: .add)
        XCTAssertEqual(d.selection?.value(x: 10, y: 10), 255)
        XCTAssertEqual(d.selection?.value(x: 60, y: 20), 255)
        drag(d, .selectRect, from: Vec2(0, 0), to: Vec2(20, 40), mode: .subtract)
        XCTAssertEqual(d.selection?.value(x: 10, y: 10), 0)
        XCTAssertEqual(d.selection?.value(x: 30, y: 10), 255)
    }

    func testSelectionToolsDoNotPaint() throws {
        let d = try makeDoc()
        d.tool = .selectRect
        XCTAssertNil(d.beginStroke(x: 50, y: 50, pressure: 1))
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty)
    }

    // A selection drawn by hand limits painting, smudging and filling

    private func line(_ d: DrawingDocument, y: Double) {
        d.beginStroke(x: 4, y: y, pressure: 1)
        d.continueStroke(x: 124, y: y, pressure: 1)
        d.endStroke()
    }

    private func alpha(_ d: DrawingDocument, _ x: Int, _ y: Int) -> UInt8 { d.layers[0].store.pixel(x: x, y: y).a }

    func testPaintStaysInsideAHandDrawnRectangleAndEllipse() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(80, 0), to: Vec2(40, 128))
        d.tool = .paint
        line(d, y: 60)
        XCTAssertGreaterThan(alpha(d, 60, 60), 0)
        XCTAssertEqual(alpha(d, 20, 60), 0)
        XCTAssertEqual(alpha(d, 100, 60), 0)
        XCTAssertNotNil(d.undo())
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty)

        drag(d, .selectEllipse, from: Vec2(30, 30), to: Vec2(90, 90))
        d.tool = .paint
        line(d, y: 60)
        XCTAssertGreaterThan(alpha(d, 60, 60), 0)
        XCTAssertEqual(alpha(d, 20, 60), 0)
        XCTAssertEqual(alpha(d, 100, 60), 0)
    }

    func testFillStaysInsideAHandDrawnSelection() throws {
        let d = try makeDoc()
        drag(d, .selectEllipse, from: Vec2(20, 20), to: Vec2(100, 100))
        d.tool = .fill
        XCTAssertNotNil(d.fill(x: 60, y: 60))
        XCTAssertEqual(alpha(d, 60, 60), 255)
        XCTAssertEqual(alpha(d, 22, 22), 0)
        XCTAssertEqual(alpha(d, 5, 5), 0)
    }

    func testSmudgeStaysInsideAHandDrawnSelection() throws {
        let d = try makeDoc()
        d.tool = .paint
        d.brushSize = 40
        line(d, y: 40)
        let before = d.layers[0].store.snapshot()
        drag(d, .selectRect, from: Vec2(0, 60), to: Vec2(128, 128))
        d.tool = .smudge
        d.brushSize = 30
        d.beginStroke(x: 64, y: 40, pressure: 1)
        d.continueStroke(x: 64, y: 110, pressure: 1)
        d.endStroke()
        for y in 0..<55 {
            for x in 0..<128 {
                let p = d.layers[0].store.pixel(x: x, y: y)
                var q = (r: UInt8(0), g: UInt8(0), b: UInt8(0), a: UInt8(0))
                if let t = before[TileKey(x / 256, y / 256)], !t.isEmpty {
                    let i = ((y % 256) * 256 + (x % 256)) * 4
                    q = (t[i], t[i + 1], t[i + 2], t[i + 3])
                }
                XCTAssertTrue(p.r == q.r && p.g == q.g && p.b == q.b && p.a == q.a, "x \(x) y \(y)")
            }
        }
    }

    func testPaintWithoutASelectionStillWorksAfterClearingOne() throws {
        let d = try makeDoc()
        drag(d, .selectRect, from: Vec2(40, 0), to: Vec2(80, 128))
        d.deselect()
        d.tool = .paint
        line(d, y: 60)
        XCTAssertGreaterThan(alpha(d, 20, 60), 0)
        XCTAssertGreaterThan(alpha(d, 100, 60), 0)
    }
}
