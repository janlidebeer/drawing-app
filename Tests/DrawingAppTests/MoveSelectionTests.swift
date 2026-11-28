import XCTest
import AppKit
import CanvasKit
@testable import DrawingApp

/// Moving selected pixels through the document, the way the canvas drives it.
final class MoveSelectionTests: XCTestCase {
    private func makeDoc() throws -> DrawingDocument {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).artpkg")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let preset = CanvasPreset(name: "test", width: 256, height: 256, dpi: 72)
        return try DrawingDocument.create(title: "T", preset: preset, at: url)
    }

    private func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> IntRect { IntRect(x0: x0, y0: y0, x1: x1, y1: y1) }

    private func alpha(_ d: DrawingDocument, _ x: Int, _ y: Int) -> UInt8 { d.layers[0].store.pixel(x: x, y: y).a }

    /// A filled 40 x 40 square at 20,20 (filled inside a selection so its edges are exact).
    private func squareDoc() throws -> DrawingDocument {
        let d = try makeDoc()
        d.select(rect: rect(20, 20, 60, 60), ellipse: false)
        d.tool = .fill
        XCTAssertNotNil(d.fill(x: 30, y: 30))
        return d
    }

    private func moveSelected(_ d: DrawingDocument, dx: Int, dy: Int) {
        d.tool = .move
        XCTAssertTrue(d.beginMove())
        d.updateMove(dx: dx / 2, dy: dy / 2)
        d.updateMove(dx: dx, dy: dy)
        XCTAssertTrue(d.endMove())
    }

    func testMoveCarriesPixelsAndSelectionTogether() throws {
        let d = try squareDoc()
        moveSelected(d, dx: 100, dy: 30)
        XCTAssertEqual(alpha(d, 130, 60), 255)
        XCTAssertEqual(alpha(d, 30, 30), 0)
        XCTAssertEqual(d.selection?.bounds, rect(120, 50, 160, 90))
        XCTAssertFalse(d.isMoving)
    }

    func testOneUndoStepPerMoveAndUndoBringsTheSelectionBack() throws {
        let d = try squareDoc()
        let before = d.layers[0].store.snapshot()
        let selectionBefore = d.selection
        d.tool = .move
        d.beginMove()
        for i in 1...10 { d.updateMove(dx: i * 5, dy: i * 2) }
        d.endMove()
        let movedSnapshot = d.layers[0].store.snapshot()
        let selectionAfter = d.selection
        XCTAssertNotEqual(selectionAfter, selectionBefore)

        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers[0].store.snapshot(), before, "one undo undoes the whole drag")
        XCTAssertEqual(d.selection, selectionBefore)

        XCTAssertNotNil(d.redo())
        XCTAssertEqual(d.layers[0].store.snapshot(), movedSnapshot)
        XCTAssertEqual(d.selection, selectionAfter)
    }

    func testCancelLeavesLayerSelectionAndUndoUntouched() throws {
        let d = try squareDoc()
        let before = d.layers[0].store.snapshot()
        let selection = d.selection
        d.tool = .move
        XCTAssertTrue(d.beginMove())
        d.updateMove(dx: 80, dy: 80)
        XCTAssertTrue(d.isMoving)
        XCTAssertNotNil(d.moveOffset)
        XCTAssertNotNil(d.cancelMove())
        XCTAssertFalse(d.isMoving)
        XCTAssertNil(d.moveOffset)
        XCTAssertEqual(d.layers[0].store.snapshot(), before)
        XCTAssertEqual(d.selection, selection)
        XCTAssertFalse(d.endMove(), "nothing is left to finish")
        // The only undo step is the fill, not a move.
        XCTAssertNotNil(d.undo())
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty)
    }

    func testDraggingBackToTheStartIsNotAnEdit() throws {
        let d = try squareDoc()
        let before = d.layers[0].store.snapshot()
        d.tool = .move
        d.beginMove()
        d.updateMove(dx: 50, dy: 50)
        d.updateMove(dx: 0, dy: 0)
        XCTAssertFalse(d.endMove())
        XCTAssertEqual(d.layers[0].store.snapshot(), before)
        XCTAssertNotNil(d.undo())
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty, "the undo step belongs to the fill")
    }

    func testMoveWithNoSelectionMovesTheWholeLayer() throws {
        let d = try squareDoc()
        d.deselect()
        moveSelected(d, dx: 60, dy: 0)
        XCTAssertEqual(alpha(d, 100, 30), 255)
        XCTAssertEqual(alpha(d, 30, 30), 0)
        XCTAssertFalse(d.hasSelection)
    }

    func testCannotMoveALockedOrHiddenLayerOrNothing() throws {
        let d = try squareDoc()
        d.setLayerLocked(0, true)
        XCTAssertFalse(d.beginMove())
        d.setLayerLocked(0, false)
        d.setLayerVisible(0, false)
        XCTAssertFalse(d.beginMove())
        d.setLayerVisible(0, true)
        d.select(rect: rect(150, 150, 200, 200), ellipse: false)
        XCTAssertFalse(d.beginMove(), "the selection holds no colour")
        XCTAssertFalse(d.isMoving)
    }

    func testPaintingAfterAMoveStaysInsideTheMovedSelection() throws {
        let d = try squareDoc()
        moveSelected(d, dx: 120, dy: 0)
        d.tool = .paint
        d.beginStroke(x: 4, y: 40, pressure: 1)
        d.continueStroke(x: 250, y: 40, pressure: 1)
        d.endStroke()
        XCTAssertGreaterThan(alpha(d, 160, 45), 0)
        XCTAssertEqual(alpha(d, 100, 45), 0, "the old selection place is no longer selected")
        XCTAssertEqual(alpha(d, 200, 45), 0)
    }

    func testMoveIsOneUndoStepAmongOthers() throws {
        let d = try squareDoc()
        moveSelected(d, dx: 100, dy: 0)
        moveSelected(d, dx: 0, dy: 100)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(alpha(d, 130, 40), 255, "only the second move was undone")
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(alpha(d, 30, 30), 255, "the first move was undone")
        XCTAssertNotNil(d.undo())
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty, "then the fill")
    }

    // The outline and the pixels share one mapping, so they stay together when zoomed or rotated.

    private let viewports: [Viewport] = [
        Viewport(viewSize: Vec2(800, 600), zoom: 1, rotation: 0, center: Vec2(128, 128)),
        Viewport(viewSize: Vec2(800, 600), zoom: 3.7, rotation: 0.4, center: Vec2(90, 70)),
        Viewport(viewSize: Vec2(1000, 700), zoom: 0.35, rotation: -1.2, center: Vec2(128, 128)),
        Viewport(viewSize: Vec2(640, 480), zoom: 12, rotation: Double.pi / 2, center: Vec2(150, 40)),
        Viewport(viewSize: Vec2(640, 480), zoom: 2.2, rotation: 3.0, center: Vec2(10, 200)),
    ]

    func testLiveOutlineLandsWhereTheMovedOutlineWillBe() throws {
        let d = try squareDoc()
        d.tool = .move
        d.beginMove()
        d.updateMove(dx: 37, dy: -13)
        let live = d.selection!.outline()
        let off = d.moveOffset!
        XCTAssertEqual(off.dx, 37)
        let offset = Vec2(Double(off.dx), Double(off.dy))
        d.endMove()
        let settled = d.selection!.outline()

        func corners(_ s: [OutlineSegment]) -> [(Int, Int)] {
            s.flatMap { [($0.x0, $0.y0), ($0.x1, $0.y1)] }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        }
        for vp in viewports {
            let a = live.flatMap { s in [(s.x0, s.y0), (s.x1, s.y1)] }.map {
                SelectionOutlineView.viewPoint(x: Double($0.0), y: Double($0.1), offset: offset, viewport: vp)
            }
            let b = settled.flatMap { s in [(s.x0, s.y0), (s.x1, s.y1)] }.map {
                SelectionOutlineView.viewPoint(x: Double($0.0), y: Double($0.1), offset: Vec2(0, 0), viewport: vp)
            }
            let key: (NSPoint, NSPoint) -> Bool = { ($0.x, $0.y) < ($1.x, $1.y) }
            let sa = a.sorted(by: key), sb = b.sorted(by: key)
            XCTAssertEqual(sa.count, sb.count)
            for (p, q) in zip(sa, sb) {
                XCTAssertEqual(p.x, q.x, accuracy: 1e-9)
                XCTAssertEqual(p.y, q.y, accuracy: 1e-9)
            }
        }
        XCTAssertEqual(corners(live).count, corners(settled).count)
    }

    func testOutlineCornersMatchTheCanvasTransformAndMapBack() {
        for vp in viewports {
            let a = vp.affine
            for (x, y) in [(0.0, 0.0), (40.0, 17.0), (255.0, 255.0)] {
                for off in [Vec2(0, 0), Vec2(37, -13), Vec2(-120, 99)] {
                    let p = SelectionOutlineView.viewPoint(x: x, y: y, offset: off, viewport: vp)
                    let cx = x + off.x, cy = y + off.y
                    XCTAssertEqual(Double(p.x), a.a * cx + a.c * cy + a.tx, accuracy: 1e-6)
                    XCTAssertEqual(Double(p.y), a.b * cx + a.d * cy + a.ty, accuracy: 1e-6)
                    let back = vp.viewToCanvas(Vec2(Double(p.x), Double(p.y)))
                    XCTAssertEqual(back.x, cx, accuracy: 1e-6)
                    XCTAssertEqual(back.y, cy, accuracy: 1e-6)
                }
            }
        }
    }
}
