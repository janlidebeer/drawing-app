import XCTest
import CanvasKit
import BrushKit
import DocumentKit
@testable import DrawingApp

final class LayerDocumentTests: XCTestCase {
    private func makeDoc() throws -> (DrawingDocument, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).artpkg")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let preset = CanvasPreset(name: "test", width: 512, height: 512, dpi: 72)
        return (try DrawingDocument.create(title: "T", preset: preset, at: url), url)
    }

    private func dot(_ d: DrawingDocument, x: Double, y: Double) {
        d.beginStroke(x: x, y: y, pressure: 1)
        d.continueStroke(x: x + 3, y: y, pressure: 1)
        d.endStroke()
    }

    private func alpha(_ d: DrawingDocument, layer: Int, x: Int, y: Int) -> UInt8 {
        d.layers[layer].store.pixel(x: x, y: y).a
    }

    func testAddLayerCanBeUndoneAndRedone() throws {
        let (d, _) = try makeDoc()
        d.addLayer()
        XCTAssertEqual(d.layers.count, 2)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers.count, 1)
        XCTAssertNotNil(d.redo())
        XCTAssertEqual(d.layers.count, 2)
        XCTAssertEqual(d.activeIndex, 1)
    }

    func testDeletedLayerComesBackWithItsPixels() throws {
        let (d, _) = try makeDoc()
        dot(d, x: 100, y: 100)
        d.addLayer()
        d.selectLayer(0)
        d.deleteActiveLayer()
        XCTAssertEqual(d.layers.count, 1)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers.count, 2)
        XCTAssertGreaterThan(alpha(d, layer: 0, x: 100, y: 100), 0)
    }

    func testStrokesAndLayerChangesUndoInOrder() throws {
        let (d, _) = try makeDoc()
        dot(d, x: 100, y: 100)
        d.addLayer()
        dot(d, x: 300, y: 300)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(alpha(d, layer: 1, x: 300, y: 300), 0)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers.count, 1)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(alpha(d, layer: 0, x: 100, y: 100), 0)
        XCTAssertNil(d.undo())
        for _ in 0..<3 { XCTAssertNotNil(d.redo()) }
        XCTAssertEqual(d.layers.count, 2)
        XCTAssertGreaterThan(alpha(d, layer: 0, x: 100, y: 100), 0)
        XCTAssertGreaterThan(alpha(d, layer: 1, x: 300, y: 300), 0)
    }

    func testMergeDownMixesPixelsAndUndoesAsOneStep() throws {
        let (d, _) = try makeDoc()
        dot(d, x: 100, y: 100)
        d.addLayer()
        dot(d, x: 300, y: 300)
        d.mergeActiveLayerDown()
        XCTAssertEqual(d.layers.count, 1)
        XCTAssertGreaterThan(alpha(d, layer: 0, x: 100, y: 100), 0)
        XCTAssertGreaterThan(alpha(d, layer: 0, x: 300, y: 300), 0)

        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers.count, 2)
        XCTAssertEqual(alpha(d, layer: 0, x: 300, y: 300), 0)
        XCTAssertGreaterThan(alpha(d, layer: 1, x: 300, y: 300), 0)

        XCTAssertNotNil(d.redo())
        XCTAssertEqual(d.layers.count, 1)
        XCTAssertGreaterThan(alpha(d, layer: 0, x: 300, y: 300), 0)
    }

    func testClearLayerIsUndoable() throws {
        let (d, _) = try makeDoc()
        dot(d, x: 100, y: 100)
        XCTAssertTrue(d.clearActiveLayer())
        XCTAssertEqual(alpha(d, layer: 0, x: 100, y: 100), 0)
        XCTAssertFalse(d.clearActiveLayer())
        XCTAssertNotNil(d.undo())
        XCTAssertGreaterThan(alpha(d, layer: 0, x: 100, y: 100), 0)
    }

    func testDraggingOpacityIsOneUndoStep() throws {
        let (d, _) = try makeDoc()
        d.setLayerOpacity(0, 0.9)
        d.setLayerOpacity(0, 0.8)
        d.setLayerOpacity(0, 0.7)
        XCTAssertEqual(d.layers[0].info.opacity, 0.7, accuracy: 1e-9)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers[0].info.opacity, 1, accuracy: 1e-9)
        XCTAssertNil(d.undo())
        XCTAssertNotNil(d.redo())
        XCTAssertEqual(d.layers[0].info.opacity, 0.7, accuracy: 1e-9)
    }

    func testRenameAndVisibilityUndo() throws {
        let (d, _) = try makeDoc()
        d.renameLayer(0, to: "Sky")
        d.setLayerVisible(0, false)
        XCTAssertEqual(d.layers[0].info.name, "Sky")
        XCTAssertNotNil(d.undo())
        XCTAssertTrue(d.layers[0].info.visible)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers[0].info.name, "Layer 1")
    }

    func testLockedLayerRefusesEdits() throws {
        let (d, _) = try makeDoc()
        dot(d, x: 100, y: 100)
        d.setLayerLocked(0, true)
        XCTAssertFalse(d.canPaint)
        XCTAssertNil(d.beginStroke(x: 10, y: 10, pressure: 1))
        XCTAssertNil(d.fill(x: 10, y: 10))
        XCTAssertFalse(d.clearActiveLayer())
        d.addLayer()
        XCTAssertFalse(d.canMergeDown)   // the layer below is locked
    }

    func testDuplicateCopiesPixelsAndStaysIndependent() throws {
        let (d, _) = try makeDoc()
        dot(d, x: 100, y: 100)
        d.duplicateActiveLayer()
        XCTAssertEqual(d.layers.count, 2)
        XCTAssertEqual(d.layers[1].info.name, "Layer 1 copy")
        XCTAssertGreaterThan(alpha(d, layer: 1, x: 100, y: 100), 0)
        XCTAssertTrue(d.clearActiveLayer())
        XCTAssertGreaterThan(alpha(d, layer: 0, x: 100, y: 100), 0)
    }

    func testLayerLimitScalesWithCanvasSize() throws {
        let (d, _) = try makeDoc()
        XCTAssertEqual(d.maxLayers, 100)
        for _ in 0..<150 { d.addLayer() }
        XCTAssertEqual(d.layers.count, 100)
    }

    func testBlendModeIsKeptWhenSavedAndReopened() throws {
        let (d, url) = try makeDoc()
        d.setLayerBlend(0, .multiply)
        d.setLayerLocked(0, true)
        d.setLayerAlphaLock(0, true)
        try d.save()
        let again = try DrawingDocument.open(at: url)
        XCTAssertEqual(again.layers[0].info.blendMode, "multiply")
        XCTAssertTrue(again.layers[0].info.locked)
        XCTAssertTrue(again.layers[0].info.alphaLock)
    }

    func testDeletedThenRestoredLayerSurvivesSaveAndReopen() throws {
        let (d, url) = try makeDoc()
        dot(d, x: 100, y: 100)
        d.addLayer()
        d.selectLayer(0)
        d.deleteActiveLayer()
        try d.save()                       // the deleted layer's files are cleaned up here
        XCTAssertNotNil(d.undo())          // ...and then it comes back
        XCTAssertEqual(d.layers.count, 2)
        try d.save()
        let again = try DrawingDocument.open(at: url)
        XCTAssertEqual(again.layers.count, 2)
        XCTAssertGreaterThan(again.layers[0].store.pixel(x: 100, y: 100).a, 0)
    }
}
