import XCTest
import CanvasKit
import BrushKit
@testable import DrawingApp

/// The same behaviours through the document, which is how the app uses them.
final class SelectionPaintingDocumentTests: XCTestCase {
    private func makeDoc() throws -> DrawingDocument {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).artpkg")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let preset = CanvasPreset(name: "test", width: 128, height: 128, dpi: 72)
        return try DrawingDocument.create(title: "T", preset: preset, at: url)
    }

    private func line(_ d: DrawingDocument, y: Double) {
        d.beginStroke(x: 4, y: y, pressure: 1)
        d.continueStroke(x: 120, y: y, pressure: 1)
        d.endStroke()
    }

    private func alpha(_ d: DrawingDocument, _ x: Int, _ y: Int) -> UInt8 { d.layers[0].store.pixel(x: x, y: y).a }

    func testStrokeStaysInsideTheSelection() throws {
        let d = try makeDoc()
        d.select(rect: IntRect(x0: 40, y0: 0, x1: 80, y1: 128), ellipse: false)
        line(d, y: 60)
        XCTAssertGreaterThan(alpha(d, 60, 60), 0)
        XCTAssertEqual(alpha(d, 20, 60), 0)
        XCTAssertEqual(alpha(d, 100, 60), 0)
    }

    func testStrokeWithoutSelectionCrossesTheCanvas() throws {
        let d = try makeDoc()
        line(d, y: 60)
        XCTAssertGreaterThan(alpha(d, 20, 60), 0)
        XCTAssertGreaterThan(alpha(d, 60, 60), 0)
        XCTAssertGreaterThan(alpha(d, 100, 60), 0)
    }

    func testUndoRestoresTheLayerAfterASelectedStroke() throws {
        let d = try makeDoc()
        d.select(rect: IntRect(x0: 40, y0: 0, x1: 80, y1: 128), ellipse: false)
        line(d, y: 60)
        XCTAssertNotNil(d.undo())
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty)
        XCTAssertTrue(d.hasSelection, "undo does not touch the selection")
        XCTAssertNotNil(d.redo())
        XCTAssertGreaterThan(alpha(d, 60, 60), 0)
    }

    func testFillStopsAtTheSelection() throws {
        let d = try makeDoc()
        d.select(rect: IntRect(x0: 10, y0: 10, x1: 50, y1: 50), ellipse: false)
        d.tool = .fill
        XCTAssertNotNil(d.fill(x: 20, y: 20))
        XCTAssertEqual(alpha(d, 20, 20), 255)
        XCTAssertEqual(alpha(d, 60, 60), 0)
        XCTAssertNil(d.fill(x: 90, y: 90), "a click outside the selection does nothing")
        XCTAssertNotNil(d.undo())
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty)
    }

    func testClearLayerOnlyClearsTheSelection() throws {
        let d = try makeDoc()
        line(d, y: 60)
        d.select(rect: IntRect(x0: 40, y0: 0, x1: 80, y1: 128), ellipse: false)
        XCTAssertTrue(d.clearActiveLayer())
        XCTAssertEqual(alpha(d, 60, 60), 0)
        XCTAssertGreaterThan(alpha(d, 20, 60), 0)
        XCTAssertGreaterThan(alpha(d, 100, 60), 0)
        XCTAssertNotNil(d.undo())
        XCTAssertGreaterThan(alpha(d, 60, 60), 0)
    }

    func testClearLayerWithoutSelectionClearsEverything() throws {
        let d = try makeDoc()
        line(d, y: 60)
        XCTAssertTrue(d.clearActiveLayer())
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty)
    }
}
