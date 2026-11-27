import XCTest
import CanvasKit
@testable import BrushKit

/// Expected values come from tools/refmodel.py, computed independently of this code.
/// Pixel values allow +/- 1 because the model rounds coverage through Float exactly like this code,
/// but a compiler may fuse multiply-adds differently.
final class StampPlannerTests: XCTestCase {
    func testLShapedPathGivesNineStampsTwoAndAHalfApart() {
        var p = StampPlanner(settings: BrushSettings(size: 10, hardness: 1, spacing: 0.25, minScale: 0, smoothing: 0))
        let all = p.begin(x: 0, y: 0, pressure: 1) + p.append(x: 10, y: 0, pressure: 1) + p.append(x: 10, y: 10, pressure: 1)
        XCTAssertEqual(all.count, 9)
        XCTAssertEqual(all[0...4].map { $0.x }, [0, 2.5, 5, 7.5, 10])
        for s in all { XCTAssertEqual(s.radius, 5, accuracy: 1e-12) }
    }

    func testSplittingASegmentDoesNotMoveStamps() {
        let settings = BrushSettings(size: 10, hardness: 1, spacing: 0.25, minScale: 0, smoothing: 0)
        var a = StampPlanner(settings: settings)
        var b = StampPlanner(settings: settings)
        let one = a.begin(x: 0, y: 0, pressure: 1) + a.append(x: 20, y: 0, pressure: 1)
        let many = b.begin(x: 0, y: 0, pressure: 1) + b.append(x: 7, y: 0, pressure: 1)
            + b.append(x: 13, y: 0, pressure: 1) + b.append(x: 20, y: 0, pressure: 1)
        XCTAssertEqual(one.count, many.count)
        for (p, q) in zip(one, many) { XCTAssertEqual(p.x, q.x, accuracy: 1e-9) }
    }

    func testPressureRampGolden() {
        // refmodel: size 20, spacing 0.3, minScale 0.2, pressure 0.2 -> 0.9 over a 30,40 segment
        var p = StampPlanner(settings: BrushSettings(size: 20, hardness: 1, spacing: 0.3, minScale: 0.2, smoothing: 0))
        let all = p.begin(x: 0, y: 0, pressure: 0.2) + p.append(x: 30, y: 40, pressure: 0.9)
        XCTAssertEqual(all.count, 15)
        XCTAssertEqual(all[0].radius, 3.6, accuracy: 1e-6)
        XCTAssertEqual(all[1].x, 1.296, accuracy: 1e-6)
        XCTAssertEqual(all[1].y, 1.728, accuracy: 1e-6)
        XCTAssertEqual(all[1].radius, 3.84192, accuracy: 1e-6)
        XCTAssertEqual(all[2].x, 2.679091, accuracy: 1e-6)
        XCTAssertEqual(all[3].radius, 4.375624, accuracy: 1e-6)
        XCTAssertEqual(all[14].x, 28.651982, accuracy: 1e-6)
        XCTAssertEqual(all[14].y, 38.202643, accuracy: 1e-6)
        XCTAssertEqual(all[14].radius, 8.94837, accuracy: 1e-6)
        XCTAssertEqual(p.distanceSinceLastStamp, 2.246696, accuracy: 1e-6)
    }

    func testRadiusNeverBelowHalfAPixel() {
        let s = BrushSettings(size: 1, minScale: 0)
        XCTAssertEqual(s.radius(pressure: 0), 0.5)
    }
}

final class StrokeEngineTests: XCTestCase {
    private let red = PaintColor(r: 255, g: 0, b: 0)

    private func hardSettings(opacity: Double = 1, erase: Bool = false, size: Double = 8) -> BrushSettings {
        BrushSettings(kind: erase ? .erase : .paint, size: size, hardness: 1, spacing: 0.1,
                      opacity: opacity, minScale: 0, smoothing: 0)
    }

    private func near(_ p: (r: UInt8, g: UInt8, b: UInt8, a: UInt8), _ e: [Int], _ message: String = "",
                      file: StaticString = #filePath, line: UInt = #line) {
        for (got, want) in zip([p.r, p.g, p.b, p.a].map(Int.init), e) {
            XCTAssertLessThanOrEqual(abs(got - want), 1, "\(message) got \([p.r, p.g, p.b, p.a]) want \(e)", file: file, line: line)
        }
    }

    func testSingleStampGolden() {
        let layer = TileStore(width: 32, height: 32)
        let e = StrokeEngine(layer: layer, settings: hardSettings(), color: red)
        e.begin(x: 16, y: 16, pressure: 1)
        e.end(history: nil)
        near(layer.pixel(x: 16, y: 16), [255, 0, 0, 255], "inside")
        near(layer.pixel(x: 19, y: 16), [114, 0, 0, 114], "edge")
        near(layer.pixel(x: 20, y: 16), [0, 0, 0, 0], "outside")
        near(layer.pixel(x: 0, y: 0), [0, 0, 0, 0], "far")
    }

    func testOpacityCapsOverlappingStamps() {
        let layer = TileStore(width: 32, height: 32)
        let e = StrokeEngine(layer: layer, settings: hardSettings(opacity: 0.5), color: PaintColor(r: 0, g: 0, b: 255))
        e.begin(x: 16, y: 16, pressure: 1)
        for i in 1..<40 { e.append(x: 16 + Double(i) * 0.1, y: 16, pressure: 1) }
        e.end(history: nil)
        near(layer.pixel(x: 18, y: 16), [0, 0, 128, 128])
    }

    func testBeginReportsDirtyRectInsideTheCanvas() {
        let layer = TileStore(width: 32, height: 32)
        let e = StrokeEngine(layer: layer, settings: hardSettings(), color: red)
        let rect = e.begin(x: 16, y: 16, pressure: 1)
        XCTAssertNotNil(rect)
        if let r = rect {
            XCTAssertGreaterThanOrEqual(r.x0, 0)
            XCTAssertLessThanOrEqual(r.x1, 32)
            XCTAssertTrue(r.x0 <= 16 && r.x1 >= 17 && r.y0 <= 16 && r.y1 >= 17)
        }
    }

    func testStrokeOffTheCanvasDoesNothingAndDoesNotCrash() {
        let layer = TileStore(width: 32, height: 32)
        let e = StrokeEngine(layer: layer, settings: hardSettings(), color: red)
        XCTAssertNil(e.begin(x: -100, y: -100, pressure: 1))
        e.end(history: nil)
        XCTAssertTrue(layer.tiles.isEmpty)
    }

    func testEraserCentreClearsAndSameSizeLeavesFaintResidue() {
        let layer = TileStore(width: 32, height: 32)
        let h = UndoHistory()
        let paint = StrokeEngine(layer: layer, settings: hardSettings(), color: red)
        paint.begin(x: 16, y: 16, pressure: 1)
        paint.end(history: h)
        let erase = StrokeEngine(layer: layer, settings: hardSettings(erase: true), color: red)
        erase.begin(x: 16, y: 16, pressure: 1)
        erase.end(history: h)
        near(layer.pixel(x: 16, y: 16), [0, 0, 0, 0], "centre")
        let residue = Int(layer.pixel(x: 19, y: 16).a)
        XCTAssertGreaterThan(residue, 0)          // refmodel: 63
        XCTAssertLessThanOrEqual(residue, 64)
    }

    func testBiggerEraserEmptiesTileAndTileIsDropped() {
        let layer = TileStore(width: 32, height: 32)
        let paint = StrokeEngine(layer: layer, settings: hardSettings(), color: red)
        paint.begin(x: 16, y: 16, pressure: 1)
        paint.end(history: nil)
        let erase = StrokeEngine(layer: layer, settings: hardSettings(erase: true, size: 12), color: red)
        erase.begin(x: 16, y: 16, pressure: 1)
        erase.end(history: nil)
        XCTAssertTrue(layer.tiles.isEmpty)
    }

    func testStrokeAcrossTileBoundaryUndoesAndRedoesExactly() {
        let layer = TileStore(width: 600, height: 300)
        let h = UndoHistory()
        let before = layer.snapshot()
        let e = StrokeEngine(layer: layer, settings: hardSettings(size: 30),
                             color: PaintColor(r: 10, g: 20, b: 30))
        e.begin(x: 250, y: 100, pressure: 1)
        e.append(x: 270, y: 100, pressure: 1)
        let touched = e.end(history: h)
        XCTAssertGreaterThanOrEqual(touched.count, 2)
        let after = layer.snapshot()
        XCTAssertGreaterThanOrEqual(after.count, 2)

        h.undo(on: layer)
        XCTAssertEqual(layer.snapshot(), before)
        h.redo(on: layer)
        XCTAssertEqual(layer.snapshot(), after)
    }

    func testCancelRestoresTheLayer() {
        let layer = TileStore(width: 64, height: 64)
        layer.setPixel(x: 5, y: 5, r: 1, g: 2, b: 3, a: 255)
        let before = layer.snapshot()
        let e = StrokeEngine(layer: layer, settings: hardSettings(), color: red)
        e.begin(x: 5, y: 5, pressure: 1)
        e.append(x: 40, y: 40, pressure: 1)
        e.cancel()
        XCTAssertEqual(layer.snapshot(), before)
    }

    /// A thin brush at light pressure used to break a diagonal line into faint dots (the export showed a
    /// dotted trail). refmodel: the weakest point along the line is 125 of 255 with the fix, 12 without.
    func testThinDiagonalLineStaysContinuous() {
        let layer = TileStore(width: 300, height: 300)
        let settings = BrushSettings(size: 3, hardness: 0.85, spacing: 0.1, minScale: 0.2, smoothing: 0.2)
        let e = StrokeEngine(layer: layer, settings: settings, color: PaintColor(r: 28, g: 28, b: 28))
        e.begin(x: 10, y: 10, pressure: 0)
        for i in 1...100 { e.append(x: 10 + Double(i) * 2.5, y: 10 + Double(i) * 1.75, pressure: 0) }
        e.end(history: nil)
        var weakest = 255
        for i in 10..<90 {
            let cx = Int(10 + Double(i) * 2.5)
            let cy = Int(10 + Double(i) * 1.75)
            var best = 0
            for dy in -1...1 { for dx in -1...1 { best = max(best, Int(layer.pixel(x: cx + dx, y: cy + dy).a)) } }
            weakest = min(weakest, best)
        }
        XCTAssertGreaterThanOrEqual(weakest, 100)
    }
}


final class SmudgeEngineTests: XCTestCase {
    private func redLeftHalf() -> TileStore {
        let s = TileStore(width: 200, height: 100)
        for y in 0..<100 { for x in 0..<100 { s.setPixel(x: x, y: y, r: 255, g: 0, b: 0, a: 255) } }
        return s
    }

    private func settings() -> BrushSettings {
        BrushSettings(kind: .smudge, size: 30, hardness: 0.5, spacing: 0.1, opacity: 1, minScale: 1, smoothing: 0)
    }

    func testDraggingAcrossAnEdgeDragsColourOut() {
        let s = redLeftHalf()
        let e = SmudgeEngine(layer: s, settings: settings())
        e.begin(x: 80, y: 50, pressure: 1)
        var steps = 0
        for x in stride(from: 85.0, through: 140.0, by: 5.0) {
            if e.append(x: x, y: 50, pressure: 1) != nil { steps += 1 }
        }
        XCTAssertGreaterThan(steps, 0)
        let smeared = s.pixel(x: 115, y: 50)
        XCTAssertGreaterThan(smeared.a, 30)
        XCTAssertGreaterThan(smeared.r, 30)
        XCTAssertEqual(s.pixel(x: 190, y: 50).a, 0)
        XCTAssertEqual(s.pixel(x: 10, y: 90).a, 255)
    }

    func testSmudgeKeepsPremultipliedColourValid() {
        let s = redLeftHalf()
        let e = SmudgeEngine(layer: s, settings: settings())
        e.begin(x: 80, y: 50, pressure: 1)
        for x in stride(from: 85.0, through: 160.0, by: 5.0) { e.append(x: x, y: 50, pressure: 1) }
        for x in 90..<170 {
            let p = s.pixel(x: x, y: 50)
            XCTAssertLessThanOrEqual(Int(p.r), Int(p.a) + 1, "red above alpha at x \(x)")
        }
    }

    func testUndoRestoresTheLayer() {
        let s = redLeftHalf()
        let before = s.snapshot()
        let e = SmudgeEngine(layer: s, settings: settings())
        let history = UndoHistory()
        e.begin(x: 80, y: 50, pressure: 1)
        for x in stride(from: 85.0, through: 140.0, by: 5.0) { e.append(x: x, y: 50, pressure: 1) }
        let touched = e.end(history: history)
        XCTAssertFalse(touched.isEmpty)
        XCTAssertNotEqual(s.snapshot(), before)
        history.undo(on: s)
        XCTAssertEqual(s.snapshot(), before)
    }

    func testSmudgingNothingLeavesTheLayerEmpty() {
        let s = TileStore(width: 200, height: 100)
        let e = SmudgeEngine(layer: s, settings: settings())
        e.begin(x: 20, y: 50, pressure: 1)
        for x in stride(from: 25.0, through: 100.0, by: 5.0) { e.append(x: x, y: 50, pressure: 1) }
        e.end(history: nil)
        XCTAssertTrue(s.tiles.isEmpty)
    }

    func testCancelPutsPixelsBack() {
        let s = redLeftHalf()
        let before = s.snapshot()
        let e = SmudgeEngine(layer: s, settings: settings())
        e.begin(x: 80, y: 50, pressure: 1)
        for x in stride(from: 85.0, through: 140.0, by: 5.0) { e.append(x: x, y: 50, pressure: 1) }
        e.cancel()
        XCTAssertEqual(s.snapshot(), before)
    }
}


final class AlphaLockTests: XCTestCase {
    func testPaintOnlyColoursPixelsThatAlreadyHaveColourAndKeepsTheirAlpha() {
        let s = TileStore(width: 128, height: 128)
        for y in 50..<60 { for x in 50..<60 { s.setPixel(x: x, y: y, r: 255, g: 0, b: 0, a: 255) } }
        s.setPixel(x: 52, y: 52, r: 128, g: 0, b: 0, a: 128)
        let settings = BrushSettings(kind: .paint, size: 30, hardness: 1, spacing: 0.1, opacity: 1,
                                     minScale: 1, smoothing: 0, alphaLock: true)
        let e = StrokeEngine(layer: s, settings: settings, color: PaintColor(r: 0, g: 0, b: 255))
        e.begin(x: 55, y: 55, pressure: 1)
        e.append(x: 56, y: 55, pressure: 1)
        e.end(history: nil)

        let solid = s.pixel(x: 55, y: 55)
        XCTAssertEqual([solid.r, solid.g, solid.b, solid.a], [0, 0, 255, 255])
        let faint = s.pixel(x: 52, y: 52)
        XCTAssertEqual(faint.a, 128)
        XCTAssertEqual(faint.r, 0)
        XCTAssertEqual(Int(faint.b), 128, accuracy: 1)
        XCTAssertEqual(s.pixel(x: 65, y: 55).a, 0)
        XCTAssertEqual(s.pixel(x: 45, y: 55).a, 0)
    }

    func testEraseDoesNothingUnderAlphaLock() {
        let s = TileStore(width: 128, height: 128)
        s.setPixel(x: 55, y: 55, r: 255, g: 0, b: 0, a: 255)
        let settings = BrushSettings(kind: .erase, size: 30, hardness: 1, spacing: 0.1, opacity: 1,
                                     minScale: 1, smoothing: 0, alphaLock: true)
        let e = StrokeEngine(layer: s, settings: settings, color: PaintColor(r: 0, g: 0, b: 0))
        e.begin(x: 55, y: 55, pressure: 1)
        e.end(history: nil)
        XCTAssertEqual(s.pixel(x: 55, y: 55).a, 255)
    }

    func testSmudgeUnderAlphaLockKeepsAlphaAndStaysInsideTheShape() {
        let s = TileStore(width: 200, height: 100)
        for y in 40..<60 { for x in 20..<100 { s.setPixel(x: x, y: y, r: 255, g: 0, b: 0, a: 255) } }
        for y in 40..<60 { for x in 100..<180 { s.setPixel(x: x, y: y, r: 0, g: 0, b: 255, a: 255) } }
        let settings = BrushSettings(kind: .smudge, size: 30, hardness: 0.5, spacing: 0.1, opacity: 1,
                                     minScale: 1, smoothing: 0, alphaLock: true)
        let e = SmudgeEngine(layer: s, settings: settings)
        e.begin(x: 80, y: 50, pressure: 1)
        for x in stride(from: 85.0, through: 140.0, by: 5.0) { e.append(x: x, y: 50, pressure: 1) }
        e.end(history: nil)
        XCTAssertEqual(s.pixel(x: 120, y: 50).a, 255)
        XCTAssertGreaterThan(s.pixel(x: 120, y: 50).r, 0)     // red was dragged into the blue
        XCTAssertEqual(s.pixel(x: 120, y: 20).a, 0)           // nothing leaked outside the shape
    }
}
