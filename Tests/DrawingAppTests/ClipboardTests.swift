import XCTest
import CanvasKit
@testable import DrawingApp

final class ClipboardTests: XCTestCase {
    private func makeDoc() throws -> (DrawingDocument, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).artpkg")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let preset = CanvasPreset(name: "test", width: 256, height: 256, dpi: 72)
        return (try DrawingDocument.create(title: "T", preset: preset, at: url), url)
    }

    private func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> IntRect { IntRect(x0: x0, y0: y0, x1: x1, y1: y1) }

    /// A filled 40 x 40 square at 20,20, still selected.
    private func squareDoc() throws -> (DrawingDocument, URL) {
        let (d, url) = try makeDoc()
        d.select(rect: rect(20, 20, 60, 60), ellipse: false)
        d.tool = .fill
        XCTAssertNotNil(d.fill(x: 30, y: 30))
        return (d, url)
    }

    private func alpha(_ d: DrawingDocument, layer: Int = 0, _ x: Int, _ y: Int) -> UInt8 { d.layers[layer].store.pixel(x: x, y: y).a }

    func testCopyThenPasteInPlaceMakesAnIdenticalLayerAbove() throws {
        let (d, _) = try squareDoc()
        let clip = d.copySelection()!
        XCTAssertEqual(clip.width, 40)
        XCTAssertTrue(d.paste(clip, inPlace: true))
        XCTAssertEqual(d.layers.count, 2)
        XCTAssertEqual(d.activeIndex, 1)
        XCTAssertEqual(d.layers[1].store.snapshot(), d.layers[0].store.snapshot())
        XCTAssertEqual(d.selection?.bounds, rect(20, 20, 60, 60))
        XCTAssertEqual(d.tool, .move)
        XCTAssertEqual(alpha(d, layer: 0, 30, 30), 255, "the original is untouched by a copy")
    }

    func testPasteIsOneUndoStepAndRedoBringsItBack() throws {
        let (d, _) = try squareDoc()
        d.paste(d.copySelection()!, inPlace: true)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers.count, 1)
        XCTAssertNotNil(d.redo())
        XCTAssertEqual(d.layers.count, 2)
        XCTAssertEqual(alpha(d, layer: 1, 30, 30), 255)
    }

    func testPastedLayerSurvivesSaveAndReopen() throws {
        let (d, url) = try squareDoc()
        d.paste(d.copySelection()!, inPlace: true)
        try d.save()
        let reopened = try DrawingDocument.open(at: url)
        XCTAssertEqual(reopened.layers.count, 2)
        XCTAssertEqual(reopened.layers[1].store.pixel(x: 30, y: 30).a, 255)
        XCTAssertEqual(reopened.layers[1].store.pixel(x: 80, y: 80).a, 0)
    }

    func testCutRemovesThePixelsInOneUndoStepAndKeepsACopy() throws {
        let (d, _) = try squareDoc()
        let before = d.layers[0].store.snapshot()
        let clip = d.cutSelection()
        XCTAssertNotNil(clip)
        XCTAssertEqual(clip?.width, 40)
        XCTAssertEqual(alpha(d, 30, 30), 0)
        XCTAssertNotNil(d.undo())
        XCTAssertEqual(d.layers[0].store.snapshot(), before)
        XCTAssertNotNil(d.redo())
        XCTAssertEqual(alpha(d, 30, 30), 0)
        d.paste(clip!, inPlace: true)
        XCTAssertEqual(alpha(d, layer: 1, 30, 30), 255)
    }

    func testCutOnlyTakesTheSelection() throws {
        let (d, _) = try makeDoc()
        d.tool = .fill
        XCTAssertNotNil(d.fill(x: 5, y: 5))
        d.select(rect: rect(0, 0, 100, 256), ellipse: false)
        let clip = d.cutSelection()!
        XCTAssertEqual(clip.width, 100)
        XCTAssertEqual(alpha(d, 50, 50), 0)
        XCTAssertEqual(alpha(d, 150, 50), 255)
    }

    func testCopyWithNoSelectionCopiesTheWholeLayerContent() throws {
        let (d, _) = try squareDoc()
        d.deselect()
        let clip = d.copySelection()!
        XCTAssertEqual(clip.x, 20)
        XCTAssertEqual(clip.width, 40)
        let cut = d.cutSelection()
        XCTAssertNotNil(cut)
        XCTAssertTrue(d.layers[0].store.snapshot().isEmpty)
    }

    func testPasteFromElsewhereIsCentred() throws {
        let (d, _) = try makeDoc()
        let clip = ClipImage(x: 0, y: 0, width: 20, height: 20, rgba: [UInt8](repeating: 255, count: 1600))
        XCTAssertTrue(d.paste(clip, inPlace: false))
        XCTAssertEqual(d.selection?.bounds, rect(118, 118, 138, 138))
        XCTAssertEqual(alpha(d, layer: 1, 118, 118), 255)
        XCTAssertEqual(alpha(d, layer: 1, 117, 118), 0)
    }

    func testPasteLargerThanTheCanvasIsCropped() throws {
        let (d, _) = try makeDoc()
        let clip = ClipImage(x: 0, y: 0, width: 400, height: 400, rgba: [UInt8](repeating: 255, count: 400 * 400 * 4))
        XCTAssertTrue(d.paste(clip, inPlace: false))
        XCTAssertEqual(d.selection?.bounds, rect(0, 0, 256, 256))
    }

    func testCannotCutOrPasteWhenLockedOrAtTheLayerLimit() throws {
        let (d, _) = try squareDoc()
        let clip = d.copySelection()!
        d.setLayerLocked(0, true)
        XCTAssertNil(d.cutSelection())
        XCTAssertNotNil(d.copySelection(), "copying a locked layer is fine")
        d.setLayerLocked(0, false)
        while d.canAddLayer { d.addLayer() }
        XCTAssertFalse(d.paste(clip, inPlace: true))
    }

    func testNothingToCopyFromAnEmptyLayer() throws {
        let (d, _) = try makeDoc()
        XCTAssertFalse(d.canCopy)
        XCTAssertNil(d.copySelection())
        XCTAssertNil(d.cutSelection())
    }

    // The system clipboard carries a PNG, so other apps can paste it and it can be pasted back.

    func testPNGRoundTripKeepsTransparency() throws {
        var px = [UInt8](repeating: 0, count: 4 * 4 * 4)
        func set(_ i: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) { px[i * 4] = r; px[i * 4 + 1] = g; px[i * 4 + 2] = b; px[i * 4 + 3] = a }
        set(0, 255, 0, 0, 255)
        set(1, 100, 50, 0, 128)
        set(5, 0, 0, 200, 255)
        let clip = ClipImage(x: 3, y: 4, width: 4, height: 4, rgba: px)
        let data = try ClipboardBridge.pngData(for: clip)
        let back = ClipboardBridge.clip(fromImageData: data)!
        XCTAssertEqual(back.width, 4)
        XCTAssertEqual(back.height, 4)
        for i in 0..<16 {
            XCTAssertEqual(back.rgba[i * 4 + 3], px[i * 4 + 3], "alpha of pixel \(i)")
            for ch in 0..<3 { XCTAssertEqual(Double(back.rgba[i * 4 + ch]), Double(px[i * 4 + ch]), accuracy: 2, "pixel \(i) channel \(ch)") }
        }
    }

    func testNotAnImageIsRefused() {
        XCTAssertNil(ClipboardBridge.clip(fromImageData: Data([1, 2, 3, 4])))
    }
}
