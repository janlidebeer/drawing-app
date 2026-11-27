import XCTest
import CanvasKit
@testable import DrawingApp

final class SelectionStateTests: XCTestCase {
    private func makeDoc() throws -> DrawingDocument {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).artpkg")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let preset = CanvasPreset(name: "test", width: 128, height: 128, dpi: 72)
        return try DrawingDocument.create(title: "T", preset: preset, at: url)
    }

    func testStartsWithNoSelection() throws {
        let d = try makeDoc()
        XCTAssertFalse(d.hasSelection)
        XCTAssertNil(d.selection)
    }

    func testRectangleCanBeSetAndCleared() throws {
        let d = try makeDoc()
        var changes = 0
        d.onSelectionChanged = { changes += 1 }
        d.select(rect: IntRect(x0: 10, y0: 20, x1: 50, y1: 60), ellipse: false)
        XCTAssertTrue(d.hasSelection)
        XCTAssertEqual(d.selection?.bounds, IntRect(x0: 10, y0: 20, x1: 50, y1: 60))
        d.deselect()
        XCTAssertFalse(d.hasSelection)
        XCTAssertEqual(changes, 2)
        d.deselect()
        XCTAssertEqual(changes, 2, "clearing nothing is not a change")
    }

    func testSelectAllAndInvert() throws {
        let d = try makeDoc()
        d.selectAll()
        XCTAssertEqual(d.selection?.bounds, IntRect(x0: 0, y0: 0, x1: 128, y1: 128))
        d.invertSelection()
        XCTAssertNil(d.selection, "inverting everything leaves nothing selected")
        d.invertSelection()
        XCTAssertNotNil(d.selection, "inverting nothing selects everything")
    }

    func testAddAndSubtractShapes() throws {
        let d = try makeDoc()
        d.select(rect: IntRect(x0: 0, y0: 0, x1: 20, y1: 20), ellipse: false)
        d.select(rect: IntRect(x0: 10, y0: 0, x1: 40, y1: 20), ellipse: false, mode: .add)
        XCTAssertEqual(d.selection?.bounds, IntRect(x0: 0, y0: 0, x1: 40, y1: 20))
        d.select(rect: IntRect(x0: 0, y0: 0, x1: 15, y1: 20), ellipse: false, mode: .subtract)
        XCTAssertEqual(d.selection?.value(x: 5, y: 5), 0)
        XCTAssertEqual(d.selection?.value(x: 30, y: 5), 255)
    }

    func testSelectingNothingClearsTheSelection() throws {
        let d = try makeDoc()
        d.select(rect: IntRect(x0: 0, y0: 0, x1: 10, y1: 10), ellipse: true)
        d.select(rect: IntRect(x0: 500, y0: 500, x1: 600, y1: 600), ellipse: false)
        XCTAssertFalse(d.hasSelection)
    }

    func testSelectionIsNotPartOfUndo() throws {
        let d = try makeDoc()
        d.select(rect: IntRect(x0: 0, y0: 0, x1: 10, y1: 10), ellipse: false)
        XCTAssertFalse(d.canUndo)
    }
}
