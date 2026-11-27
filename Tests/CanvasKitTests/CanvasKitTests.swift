import XCTest
@testable import CanvasKit

/// Expected values come from tools/refmodel.py.
final class TileStoreTests: XCTestCase {
    func testEmptyStoreCostsNothingAndReadsTransparent() {
        let s = TileStore(width: 600, height: 300)
        XCTAssertTrue(s.tiles.isEmpty)
        XCTAssertEqual(s.pixel(x: 10, y: 10).a, 0)
        XCTAssertEqual(s.tileColumns, 3)
        XCTAssertEqual(s.tileRows, 2)
    }

    func testSetAndReadPixelAcrossTileBoundary() {
        let s = TileStore(width: 600, height: 300)
        s.setPixel(x: 255, y: 0, r: 1, g: 2, b: 3, a: 4)
        s.setPixel(x: 256, y: 0, r: 5, g: 6, b: 7, a: 8)
        XCTAssertEqual(s.tiles.count, 2)
        XCTAssertEqual(s.pixel(x: 255, y: 0).a, 4)
        XCTAssertEqual(s.pixel(x: 256, y: 0).r, 5)
    }

    func testTileKeysCoveringRect() {
        let s = TileStore(width: 600, height: 300)
        let keys = s.tileKeys(covering: IntRect(x0: 250, y0: 250, x1: 260, y1: 260))
        XCTAssertEqual(Set(keys), Set([TileKey(0, 0), TileKey(1, 0), TileKey(0, 1), TileKey(1, 1)]))
        XCTAssertTrue(s.tileKeys(covering: IntRect(x0: 700, y0: 0, x1: 800, y1: 10)).isEmpty)
    }

    func testEdgeTileRectIsClippedToCanvas() {
        let s = TileStore(width: 600, height: 300)
        XCTAssertEqual(s.rect(of: TileKey(2, 1)), IntRect(x0: 512, y0: 256, x1: 600, y1: 300))
    }

    func testRemoveTileIfEmpty() {
        let s = TileStore(width: 100, height: 100)
        s.setPixel(x: 1, y: 1, r: 9, g: 9, b: 9, a: 9)
        s.removeTileIfEmpty(TileKey(0, 0))
        XCTAssertEqual(s.tiles.count, 1)
        s.setPixel(x: 1, y: 1, r: 0, g: 0, b: 0, a: 0)
        s.removeTileIfEmpty(TileKey(0, 0))
        XCTAssertTrue(s.tiles.isEmpty)
    }

    func testOutOfBoundsPixelsAreIgnored() {
        let s = TileStore(width: 10, height: 10)
        s.setPixel(x: -1, y: 0, r: 1, g: 1, b: 1, a: 1)
        s.setPixel(x: 10, y: 0, r: 1, g: 1, b: 1, a: 1)
        XCTAssertTrue(s.tiles.isEmpty)
    }
}

final class CompositingTests: XCTestCase {
    func testGoldenSemiTransparentRedOverWhite() {
        // premultiplied (114, 0, 0, 114) over opaque white -> (255, 141, 141, 255)
        let r = Compositing.over(src: (114, 0, 0, 114), dst: (255, 255, 255, 255))
        XCTAssertEqual([r.0, r.1, r.2, r.3], [255, 141, 141, 255])
    }

    func testTransparentLeavesBackground() {
        let r = Compositing.over(src: (0, 0, 0, 0), dst: (255, 255, 255, 255))
        XCTAssertEqual([r.0, r.1, r.2, r.3], [255, 255, 255, 255])
    }

    func testOpaqueSourceCoversBackground() {
        let r = Compositing.over(src: (255, 0, 0, 255), dst: (255, 255, 255, 255))
        XCTAssertEqual([r.0, r.1, r.2, r.3], [255, 0, 0, 255])
    }

    func testFlattenOverTransparentBackgroundKeepsPixel() {
        let s = TileStore(width: 4, height: 4)
        s.setPixel(x: 1, y: 1, r: 114, g: 0, b: 0, a: 114)
        let flat = Compositing.flattenAll(layer: s, background: nil)
        let i = (1 * 4 + 1) * 4
        XCTAssertEqual(Array(flat[i..<i + 4]), [114, 0, 0, 114])
    }

    func testFlattenOverWhiteIsOpaqueEverywhere() {
        let s = TileStore(width: 4, height: 4)
        s.setPixel(x: 1, y: 1, r: 114, g: 0, b: 0, a: 114)
        let flat = Compositing.flattenAll(layer: s, background: (255, 255, 255, 255))
        XCTAssertEqual(flat.count, 4 * 4 * 4)
        for p in stride(from: 3, to: flat.count, by: 4) { XCTAssertEqual(flat[p], 255) }
        let i = (1 * 4 + 1) * 4
        XCTAssertEqual(Array(flat[i..<i + 4]), [255, 141, 141, 255])
    }

    func testFlattenRegionMatchesWholeImage() {
        let s = TileStore(width: 300, height: 40)
        s.setPixel(x: 260, y: 5, r: 10, g: 20, b: 30, a: 255)
        let bg: (UInt8, UInt8, UInt8, UInt8) = (200, 200, 200, 255)
        let all = Compositing.flattenAll(layer: s, background: bg)
        let part = Compositing.flatten(layer: s, background: bg, rect: IntRect(x0: 250, y0: 0, x1: 270, y1: 10))
        XCTAssertEqual(part.count, 20 * 10 * 4)
        for y in 0..<10 {
            for x in 0..<20 {
                let a = ((y) * 300 + (x + 250)) * 4
                let b = (y * 20 + x) * 4
                XCTAssertEqual(Array(all[a..<a + 4]), Array(part[b..<b + 4]), "pixel \(x + 250),\(y)")
            }
        }
    }
}

final class LayerCompositingTests: XCTestCase {
    private let white: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255)

    private func px(_ flat: [UInt8], _ i: Int = 0) -> [UInt8] { Array(flat[i..<i + 4]) }

    func testTopLayerCoversBottomLayerWhenOpaque() {
        let bottom = TileStore(width: 4, height: 4)
        let top = TileStore(width: 4, height: 4)
        bottom.setPixel(x: 1, y: 1, r: 255, g: 0, b: 0, a: 255)
        top.setPixel(x: 1, y: 1, r: 0, g: 0, b: 255, a: 255)
        let flat = Compositing.flattenAll(layers: [CompositeLayer(store: bottom), CompositeLayer(store: top)], background: white)
        XCTAssertEqual(px(flat, (1 * 4 + 1) * 4), [0, 0, 255, 255])
    }

    func testHalfTransparentTopLayerBlendsWithBottom() {
        let bottom = TileStore(width: 4, height: 4)
        let top = TileStore(width: 4, height: 4)
        bottom.setPixel(x: 1, y: 1, r: 255, g: 0, b: 0, a: 255)
        top.setPixel(x: 1, y: 1, r: 0, g: 0, b: 128, a: 128)
        let flat = Compositing.flattenAll(layers: [CompositeLayer(store: bottom), CompositeLayer(store: top)], background: white)
        XCTAssertEqual(px(flat, (1 * 4 + 1) * 4), [127, 0, 128, 255])
    }

    func testLayerOpacityScalesThePixel() {
        let s = TileStore(width: 4, height: 4)
        s.setPixel(x: 1, y: 1, r: 255, g: 0, b: 0, a: 255)
        let flat = Compositing.flattenAll(layers: [CompositeLayer(store: s, opacity: 0.5)], background: white)
        XCTAssertEqual(px(flat, (1 * 4 + 1) * 4), [255, 127, 127, 255])
    }

    func testZeroOpacityLayerIsInvisible() {
        let s = TileStore(width: 4, height: 4)
        s.setPixel(x: 1, y: 1, r: 255, g: 0, b: 0, a: 255)
        let flat = Compositing.flattenAll(layers: [CompositeLayer(store: s, opacity: 0)], background: white)
        XCTAssertEqual(px(flat, (1 * 4 + 1) * 4), [255, 255, 255, 255])
    }

    func testThumbnailHasTheRightSizeAndColours() {
        let s = TileStore(width: 8, height: 4)
        for y in 0..<4 { for x in 0..<4 { s.setPixel(x: x, y: y, r: 255, g: 0, b: 0, a: 255) } }
        let t = Compositing.thumbnail(layers: [CompositeLayer(store: s)], background: white, maxDimension: 4)
        XCTAssertEqual(t.width, 4)
        XCTAssertEqual(t.height, 2)
        XCTAssertEqual(t.bytes.count, 4 * 2 * 4)
        XCTAssertEqual(px(t.bytes, 0), [255, 0, 0, 255])
        XCTAssertEqual(px(t.bytes, (1 * 4 + 3) * 4), [255, 255, 255, 255])
    }

    func testThumbnailOfASmallCanvasIsNotEnlarged() {
        let s = TileStore(width: 8, height: 4)
        let t = Compositing.thumbnail(layers: [CompositeLayer(store: s)], background: nil, maxDimension: 256)
        XCTAssertEqual(t.width, 8)
        XCTAssertEqual(t.height, 4)
    }
}

final class UndoHistoryTests: XCTestCase {
    func testUndoRestoresAndRedoReapplies() {
        let s = TileStore(width: 600, height: 300)
        let h = UndoHistory()
        let before = s.snapshot()
        // an "action" that touches two tiles
        h.record(before: [TileKey(0, 0): [], TileKey(1, 0): []])
        s.setPixel(x: 255, y: 0, r: 1, g: 1, b: 1, a: 255)
        s.setPixel(x: 256, y: 0, r: 2, g: 2, b: 2, a: 255)
        let after = s.snapshot()

        XCTAssertEqual(Set(h.undo(on: s) ?? []), Set([TileKey(0, 0), TileKey(1, 0)]))
        XCTAssertEqual(s.snapshot(), before)
        XCTAssertNotNil(h.redo(on: s))
        XCTAssertEqual(s.snapshot(), after)
    }

    func testNothingToUndoReturnsNil() {
        let h = UndoHistory()
        XCTAssertNil(h.undo(on: TileStore(width: 10, height: 10)))
        XCTAssertNil(h.redo(on: TileStore(width: 10, height: 10)))
    }

    func testNewActionClearsRedo() {
        let s = TileStore(width: 10, height: 10)
        let h = UndoHistory()
        h.record(before: [TileKey(0, 0): []])
        s.setPixel(x: 0, y: 0, r: 1, g: 1, b: 1, a: 1)
        h.undo(on: s)
        XCTAssertTrue(h.canRedo)
        h.record(before: [TileKey(0, 0): []])
        XCTAssertFalse(h.canRedo)
    }

    func testLimitKeepsNewestEntries() {
        let h = UndoHistory(limit: 3)
        for _ in 0..<5 { h.record(before: [TileKey(0, 0): []]) }
        XCTAssertEqual(h.undoCount, 3)
    }

    func testDefaultLimitIs250() {
        XCTAssertEqual(UndoHistory().limit, 250)
    }
}

final class ViewportTests: XCTestCase {
    private func close(_ a: Vec2, _ b: Vec2, _ tol: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: tol, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: tol, file: file, line: line)
    }

    func testRoundTrip() {
        let vp = Viewport(viewSize: Vec2(800, 600), zoom: 1.7, rotation: 0.6, center: Vec2(300, 200))
        for p in [Vec2(0, 0), Vec2(123.4, 456.7), Vec2(2048, 2048)] {
            close(vp.viewToCanvas(vp.canvasToView(p)), p)
        }
    }

    func testAffineAgreesWithCanvasToView() {
        let vp = Viewport(viewSize: Vec2(800, 600), zoom: 1.7, rotation: 0.6, center: Vec2(300, 200))
        let m = vp.affine
        let q = Vec2(123.4, 456.7)
        close(Vec2(m.a * q.x + m.c * q.y + m.tx, m.b * q.x + m.d * q.y + m.ty), vp.canvasToView(q))
    }

    func testZoomAndRotateKeepPointUnderCursor() {
        var vp = Viewport(viewSize: Vec2(800, 600), zoom: 1.7, rotation: 0.6, center: Vec2(300, 200))
        let anchor = Vec2(210, 333)
        let before = vp.viewToCanvas(anchor)
        vp.applyZoom(factor: 1.3, about: anchor)
        close(vp.viewToCanvas(anchor), before)
        vp.applyRotation(delta: 0.4, about: anchor)
        close(vp.viewToCanvas(anchor), before)
    }

    func testFitIsLimitedByShorterSide() {
        var vp = Viewport(viewSize: Vec2(800, 600))
        vp.fit(canvasWidth: 2048, canvasHeight: 2048)
        XCTAssertEqual(vp.zoom, (600.0 - 48) / 2048, accuracy: 1e-12)
        XCTAssertEqual(vp.canvasToView(Vec2(0, 0)).y, 24, accuracy: 1e-9)
    }

    func testPanMovesContentByFingerDeltaEvenWhenRotated() {
        var vp = Viewport(viewSize: Vec2(800, 600), zoom: 2, rotation: .pi / 2, center: Vec2(100, 100))
        let c = vp.viewToCanvas(Vec2(400, 300))
        vp.pan(byView: Vec2(30, 0))
        close(vp.canvasToView(c), Vec2(430, 300))
    }

    func testZoomIsClamped() {
        var vp = Viewport(viewSize: Vec2(800, 600))
        for _ in 0..<200 { vp.applyZoom(factor: 2, about: Vec2(400, 300)) }
        XCTAssertEqual(vp.zoom, 64)
        for _ in 0..<400 { vp.applyZoom(factor: 0.5, about: Vec2(400, 300)) }
        XCTAssertEqual(vp.zoom, 0.02, accuracy: 1e-12)
    }
}


final class FloodFillTests: XCTestCase {
    private let red: (r: UInt8, g: UInt8, b: UInt8) = (255, 0, 0)

    func testEmptyLayerFillsEverywhere() {
        let s = TileStore(width: 300, height: 200)
        let r = FloodFill.fill(layer: s, x: 10, y: 10, color: red, tolerance: 0)
        XCTAssertNotNil(r)
        XCTAssertEqual(r?.pixelCount, 300 * 200)
        XCTAssertEqual(r?.before.count, 2)
        let p = s.pixel(x: 299, y: 199)
        XCTAssertEqual([p.r, p.g, p.b, p.a], [255, 0, 0, 255])
    }

    func testFillStopsAtAWall() {
        let s = TileStore(width: 300, height: 200)
        for y in 0..<200 { s.setPixel(x: 100, y: y, r: 0, g: 0, b: 0, a: 255) }
        let r = FloodFill.fill(layer: s, x: 10, y: 10, color: red, tolerance: 0)
        XCTAssertEqual(r?.pixelCount, 100 * 200)
        XCTAssertEqual(s.pixel(x: 99, y: 5).r, 255)
        XCTAssertEqual(s.pixel(x: 100, y: 5).r, 0)
        XCTAssertEqual(s.pixel(x: 101, y: 5).a, 0)
    }

    func testFillFollowsACorridorAroundACorner() {
        // A wall with a gap at the bottom: the fill goes round it.
        let s = TileStore(width: 120, height: 80)
        for y in 0..<70 { s.setPixel(x: 60, y: y, r: 0, g: 0, b: 0, a: 255) }
        let r = FloodFill.fill(layer: s, x: 5, y: 5, color: red, tolerance: 0)
        XCTAssertEqual(r?.pixelCount, 120 * 80 - 70)
        XCTAssertEqual(s.pixel(x: 119, y: 0).a, 255)
    }

    func testToleranceCrossesASoftEdgeOnlyWhenLargeEnough() {
        func build() -> TileStore {
            let s = TileStore(width: 100, height: 10)
            for y in 0..<10 { s.setPixel(x: 50, y: y, r: 0, g: 0, b: 0, a: 20) }
            return s
        }
        let tight = build()
        let a = FloodFill.fill(layer: tight, x: 5, y: 5, color: red, tolerance: 5)
        XCTAssertEqual(a?.pixelCount, 50 * 10)
        let loose = build()
        let b = FloodFill.fill(layer: loose, x: 5, y: 5, color: red, tolerance: 30)
        XCTAssertEqual(b?.pixelCount, 100 * 10)
    }

    func testFillingWithTheSameColourChangesNothing() {
        let s = TileStore(width: 64, height: 64)
        XCTAssertNotNil(FloodFill.fill(layer: s, x: 1, y: 1, color: red, tolerance: 0))
        XCTAssertNil(FloodFill.fill(layer: s, x: 1, y: 1, color: red, tolerance: 0))
    }

    func testOutsideTheCanvasDoesNothing() {
        let s = TileStore(width: 64, height: 64)
        XCTAssertNil(FloodFill.fill(layer: s, x: -1, y: 5, color: red, tolerance: 0))
        XCTAssertNil(FloodFill.fill(layer: s, x: 5, y: 64, color: red, tolerance: 0))
        XCTAssertTrue(s.tiles.isEmpty)
    }

    func testUndoPutsTheLayerBack() {
        let s = TileStore(width: 300, height: 200)
        s.setPixel(x: 7, y: 7, r: 9, g: 9, b: 9, a: 255)
        let before = s.snapshot()
        let history = UndoHistory()
        let r = FloodFill.fill(layer: s, x: 100, y: 100, color: red, tolerance: 0)!
        history.record(before: r.before)
        XCTAssertNotEqual(s.snapshot(), before)
        history.undo(on: s)
        XCTAssertEqual(s.snapshot(), before)
        history.redo(on: s)
        XCTAssertEqual(s.pixel(x: 100, y: 100).r, 255)
    }
}


final class BlendModeTests: XCTestCase {
    private let white: Compositing.Pixel = (255, 255, 255, 255)

    private func flat(bottom: Compositing.Pixel, top: Compositing.Pixel, mode: BlendMode) -> Compositing.Pixel {
        let b = TileStore(width: 4, height: 4)
        let t = TileStore(width: 4, height: 4)
        b.setPixel(x: 1, y: 1, r: bottom.0, g: bottom.1, b: bottom.2, a: bottom.3)
        t.setPixel(x: 1, y: 1, r: top.0, g: top.1, b: top.2, a: top.3)
        let out = Compositing.flatten(layers: [CompositeLayer(store: b), CompositeLayer(store: t, blend: mode)],
                                      background: white, rect: IntRect(x0: 1, y0: 1, x1: 2, y1: 2))
        return (out[0], out[1], out[2], out[3])
    }

    private func assertPixel(_ p: Compositing.Pixel, _ r: Int, _ g: Int, _ b: Int, _ a: Int,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Int(p.0), r, accuracy: 1, file: file, line: line)
        XCTAssertEqual(Int(p.1), g, accuracy: 1, file: file, line: line)
        XCTAssertEqual(Int(p.2), b, accuracy: 1, file: file, line: line)
        XCTAssertEqual(Int(p.3), a, accuracy: 1, file: file, line: line)
    }

    func testMultiplyDarkens() {
        assertPixel(flat(bottom: (200, 100, 50, 255), top: (128, 128, 128, 255), mode: .multiply), 100, 50, 25, 255)
    }

    func testScreenLightens() {
        assertPixel(flat(bottom: (100, 100, 100, 255), top: (100, 100, 100, 255), mode: .screen), 161, 161, 161, 255)
    }

    func testDarkenAndLightenPickPerChannel() {
        assertPixel(flat(bottom: (10, 200, 30, 255), top: (50, 100, 90, 255), mode: .darken), 10, 100, 30, 255)
        assertPixel(flat(bottom: (10, 200, 30, 255), top: (50, 100, 90, 255), mode: .lighten), 50, 200, 90, 255)
    }

    func testDifferenceOfEqualColoursIsBlack() {
        assertPixel(flat(bottom: (90, 140, 200, 255), top: (90, 140, 200, 255), mode: .difference), 0, 0, 0, 255)
    }

    func testAddClipsAtWhite() {
        assertPixel(flat(bottom: (200, 100, 0, 255), top: (100, 100, 100, 255), mode: .add), 255, 200, 100, 255)
    }

    func testNormalIsUnchangedByTheBlendCode() {
        assertPixel(flat(bottom: (200, 100, 50, 255), top: (1, 2, 3, 255), mode: .normal), 1, 2, 3, 255)
    }

    func testBlendOverNothingJustShowsTheSource() {
        let src: Compositing.Pixel = (10, 20, 30, 40)
        let out = Compositing.blendPixel(src: src, dst: (0, 0, 0, 0), mode: .multiply)
        XCTAssertEqual([out.0, out.1, out.2, out.3], [10, 20, 30, 40])
    }

    func testBlendedResultIsAlwaysValidPremultiplied() {
        for mode in BlendMode.allCases {
            for s in stride(from: 1, through: 255, by: 37) {
                for d in stride(from: 1, through: 255, by: 41) {
                    let p = Compositing.blendPixel(src: (UInt8(s / 2), UInt8(s / 3), UInt8(s / 4), UInt8(s)),
                                                   dst: (UInt8(d / 2), UInt8(d / 5), UInt8(d / 3), UInt8(d)), mode: mode)
                    XCTAssertLessThanOrEqual(p.0, p.3, "\(mode)")
                    XCTAssertLessThanOrEqual(p.1, p.3, "\(mode)")
                    XCTAssertLessThanOrEqual(p.2, p.3, "\(mode)")
                }
            }
        }
    }

    func testUnknownModeNameReadsAsNormal() {
        XCTAssertEqual(BlendMode(name: "stainedGlass"), .normal)
        XCTAssertEqual(BlendMode(name: "multiply"), .multiply)
        for m in BlendMode.allCases { XCTAssertEqual(BlendMode(name: m.rawValue), m) }
    }

    func testMergeNormalAtHalfOpacityOntoWhite() {
        let top = TileStore(width: 300, height: 300)
        let base = TileStore(width: 300, height: 300)
        top.setPixel(x: 5, y: 5, r: 255, g: 0, b: 0, a: 255)
        base.setPixel(x: 5, y: 5, r: 255, g: 255, b: 255, a: 255)
        let before = Compositing.merge(top: top, opacity: 0.5, blend: .normal, into: base)
        XCTAssertEqual(before.count, 1)
        let p = base.pixel(x: 5, y: 5)
        XCTAssertEqual(Int(p.r), 255, accuracy: 1)
        XCTAssertEqual(Int(p.g), 127, accuracy: 1)
        XCTAssertEqual(Int(p.a), 255)
    }

    func testMergeOfAHiddenLayerChangesNothingAndUndoRestores() {
        let top = TileStore(width: 300, height: 300)
        let base = TileStore(width: 300, height: 300)
        top.setPixel(x: 5, y: 5, r: 255, g: 0, b: 0, a: 255)
        XCTAssertTrue(Compositing.merge(top: top, opacity: 0, blend: .normal, into: base).isEmpty)
        XCTAssertTrue(base.tiles.isEmpty)

        let history = UndoHistory()
        history.record(before: Compositing.merge(top: top, opacity: 1, blend: .multiply, into: base))
        XCTAssertEqual(base.pixel(x: 5, y: 5).a, 255)
        history.undo(on: base)
        XCTAssertTrue(base.tiles.isEmpty)
    }

    func testFloodFillWithAlphaLockKeepsTransparency() {
        let s = TileStore(width: 64, height: 64)
        for y in 0..<10 { for x in 0..<10 { s.setPixel(x: x, y: y, r: 255, g: 0, b: 0, a: 255) } }
        s.setPixel(x: 20, y: 20, r: 100, g: 0, b: 0, a: 100)
        let r = FloodFill.fill(layer: s, x: 5, y: 5, color: (0, 0, 255), tolerance: 0, alphaLock: true)
        XCTAssertNotNil(r)
        let inside = s.pixel(x: 5, y: 5)
        XCTAssertEqual([inside.r, inside.g, inside.b, inside.a], [0, 0, 255, 255])
        XCTAssertEqual(s.pixel(x: 30, y: 30).a, 0)
        XCTAssertEqual(s.pixel(x: 20, y: 20).r, 100)   // a different region: untouched
    }
}
