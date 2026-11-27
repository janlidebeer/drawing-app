import XCTest
import CanvasKit
@testable import BrushKit

final class SelectionPaintingTests: XCTestCase {
    private let red = PaintColor(r: 255, g: 0, b: 0)
    private let band = SelectionMask.rectangle(width: 64, height: 64, rect: IntRect(x0: 20, y0: 0, x1: 40, y1: 64))

    private func hard(_ kind: BrushKind = .paint) -> BrushSettings {
        BrushSettings(kind: kind, size: 8, hardness: 1, spacing: 0.1, opacity: 1, minScale: 0, smoothing: 0)
    }

    private func drag(_ e: StrokeDrawing, from x0: Double, to x1: Double, y: Double) {
        e.begin(x: x0, y: y, pressure: 1)
        e.append(x: x1, y: y, pressure: 1)
    }

    private func fillAll(_ s: TileStore, r: UInt8, g: UInt8, b: UInt8) {
        for y in 0..<s.height { for x in 0..<s.width { s.setPixel(x: x, y: y, r: r, g: g, b: b, a: 255) } }
    }

    // Paint

    func testPaintOnlyChangesSelectedPixels() {
        let s = TileStore(width: 64, height: 64)
        let e = StrokeEngine(layer: s, settings: hard(), color: red)
        e.mask = band
        drag(e, from: 4, to: 60, y: 32)
        e.end(history: nil)
        XCTAssertEqual(s.pixel(x: 30, y: 32).a, 255)
        XCTAssertEqual(s.pixel(x: 20, y: 32).a, 255)
        XCTAssertEqual(s.pixel(x: 19, y: 32).a, 0)
        for y in 0..<64 {
            for x in 0..<64 where x < 20 || x >= 40 { XCTAssertEqual(s.pixel(x: x, y: y).a, 0, "x \(x) y \(y)") }
        }
    }

    func testPaintWithoutSelectionReachesTheWholeCanvas() {
        let s = TileStore(width: 64, height: 64)
        let e = StrokeEngine(layer: s, settings: hard(), color: red)
        drag(e, from: 4, to: 60, y: 32)
        e.end(history: nil)
        for x in [10, 30, 50] { XCTAssertEqual(s.pixel(x: x, y: 32).a, 255) }
    }

    func testPaintWithSelectionCanBeUndoneAndRedone() {
        let s = TileStore(width: 64, height: 64)
        fillAll(s, r: 0, g: 255, b: 0)
        let before = s.snapshot()
        let history = UndoHistory()
        let e = StrokeEngine(layer: s, settings: hard(), color: red)
        e.mask = band
        drag(e, from: 4, to: 60, y: 32)
        e.end(history: history)
        XCTAssertEqual(s.pixel(x: 30, y: 32).r, 255)
        XCTAssertEqual(s.pixel(x: 10, y: 32).g, 255, "outside the selection stays green")
        history.undo(on: s)
        XCTAssertEqual(s.snapshot(), before)
        history.redo(on: s)
        XCTAssertEqual(s.pixel(x: 30, y: 32).r, 255)
    }

    func testPaintOnEmptyLayerUndoLeavesItEmpty() {
        let s = TileStore(width: 64, height: 64)
        let history = UndoHistory()
        let e = StrokeEngine(layer: s, settings: hard(), color: red)
        e.mask = band
        drag(e, from: 4, to: 60, y: 32)
        e.end(history: history)
        history.undo(on: s)
        XCTAssertTrue(s.snapshot().isEmpty)
    }

    func testStrokeCompletelyOutsideSelectionLeavesNoUndoStep() {
        let s = TileStore(width: 64, height: 64)
        let history = UndoHistory()
        let e = StrokeEngine(layer: s, settings: hard(), color: red)
        e.mask = SelectionMask.rectangle(width: 64, height: 64, rect: IntRect(x0: 50, y0: 50, x1: 60, y1: 60))
        drag(e, from: 4, to: 20, y: 10)
        e.end(history: history)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(s.snapshot().isEmpty)
    }

    func testPartlySelectedPixelsGetPartOfTheColour() {
        let s = TileStore(width: 64, height: 64)
        let half = SelectionMask(width: 64, height: 64, data: [UInt8](repeating: 128, count: 64 * 64))
        let e = StrokeEngine(layer: s, settings: hard(), color: red)
        e.mask = half
        drag(e, from: 4, to: 60, y: 32)
        e.end(history: nil)
        XCTAssertEqual(Double(s.pixel(x: 30, y: 32).a), 128, accuracy: 2)
    }

    // Erase

    func testEraseOnlyRemovesSelectedPixels() {
        let s = TileStore(width: 64, height: 64)
        fillAll(s, r: 0, g: 255, b: 0)
        let e = StrokeEngine(layer: s, settings: hard(.erase), color: red)
        e.mask = band
        drag(e, from: 4, to: 60, y: 32)
        e.end(history: nil)
        XCTAssertEqual(s.pixel(x: 30, y: 32).a, 0)
        XCTAssertEqual(s.pixel(x: 10, y: 32).a, 255)
        XCTAssertEqual(s.pixel(x: 50, y: 32).a, 255)
    }

    // Smudge

    private func split() -> TileStore {
        let s = TileStore(width: 64, height: 64)
        for y in 0..<64 {
            for x in 0..<64 {
                if x < 32 { s.setPixel(x: x, y: y, r: 255, g: 0, b: 0, a: 255) } else { s.setPixel(x: x, y: y, r: 0, g: 0, b: 255, a: 255) }
            }
        }
        return s
    }

    private func smudgeSettings() -> BrushSettings {
        BrushSettings(kind: .smudge, size: 16, hardness: 1, spacing: 0.1, opacity: 1, minScale: 0, smoothing: 0)
    }

    func testSmudgeOnlyMovesSelectedPixels() {
        let s = split()
        let untouched = split()
        let e = SmudgeEngine(layer: s, settings: smudgeSettings())
        e.mask = SelectionMask.rectangle(width: 64, height: 64, rect: IntRect(x0: 36, y0: 0, x1: 64, y1: 64))
        drag(e, from: 24, to: 44, y: 32)
        e.end(history: nil)
        for y in 0..<64 {
            for x in 0..<36 {
                let a = s.pixel(x: x, y: y), b = untouched.pixel(x: x, y: y)
                XCTAssertTrue(a.r == b.r && a.g == b.g && a.b == b.b && a.a == b.a, "x \(x) y \(y)")
            }
        }
        var changed = false
        for y in 28..<36 { for x in 36..<52 where s.pixel(x: x, y: y).r > 0 { changed = true } }
        XCTAssertTrue(changed, "the smudge should have dragged red into the selected area")
    }

    func testSmudgeWithoutSelectionStillSmudges() {
        let s = split()
        let e = SmudgeEngine(layer: s, settings: smudgeSettings())
        drag(e, from: 24, to: 44, y: 32)
        e.end(history: nil)
        var changed = false
        for y in 28..<36 { for x in 32..<52 where s.pixel(x: x, y: y).r > 0 { changed = true } }
        XCTAssertTrue(changed)
    }

    func testSmudgeWithSelectionCanBeUndone() {
        let s = split()
        let before = s.snapshot()
        let history = UndoHistory()
        let e = SmudgeEngine(layer: s, settings: smudgeSettings())
        e.mask = SelectionMask.rectangle(width: 64, height: 64, rect: IntRect(x0: 36, y0: 0, x1: 64, y1: 64))
        drag(e, from: 24, to: 44, y: 32)
        e.end(history: history)
        XCTAssertNotEqual(s.snapshot(), before)
        history.undo(on: s)
        XCTAssertEqual(s.snapshot(), before)
    }
}
