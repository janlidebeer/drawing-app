import XCTest
@testable import CanvasKit

final class SelectionClipTests: XCTestCase {
    private func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> IntRect { IntRect(x0: x0, y0: y0, x1: x1, y1: y1) }

    private func layer() -> TileStore {
        let s = TileStore(width: 300, height: 200)
        for y in 40..<60 { for x in 250..<270 { s.setPixel(x: x, y: y, r: 255, g: 0, b: 0, a: 255) } }   // crosses a tile edge
        s.setPixel(x: 100, y: 100, r: 50, g: 25, b: 0, a: 128)                                           // half see-through
        return s
    }

    func testCopyIsCroppedToTheColourAndKeepsItsPlace() {
        let s = layer()
        let sel = SelectionMask.rectangle(width: 300, height: 200, rect: rect(240, 30, 290, 80))
        let c = SelectionClip.copy(from: s, mask: sel)!
        XCTAssertEqual(c.x, 250)
        XCTAssertEqual(c.y, 40)
        XCTAssertEqual(c.width, 20)
        XCTAssertEqual(c.height, 20)
        XCTAssertEqual(Array(c.rgba[0..<4]), [255, 0, 0, 255])
    }

    func testCopyKeepsTransparencyExactly() {
        let s = layer()
        let sel = SelectionMask.rectangle(width: 300, height: 200, rect: rect(90, 90, 110, 110))
        let c = SelectionClip.copy(from: s, mask: sel)!
        XCTAssertEqual(c.width, 1)
        XCTAssertEqual(c.height, 1)
        XCTAssertEqual(c.rgba, [50, 25, 0, 128])
    }

    func testCopyWithNoSelectionTakesTheWholeContent() {
        let c = SelectionClip.copy(from: layer(), mask: nil)!
        XCTAssertEqual(c.x, 100)
        XCTAssertEqual(c.y, 40)
        XCTAssertEqual(c.x + c.width, 270)
        XCTAssertEqual(c.y + c.height, 101)
    }

    func testSoftEdgeCopiesAsPartlyTransparent() {
        let s = TileStore(width: 64, height: 64)
        for y in 0..<64 { for x in 0..<64 { s.setPixel(x: x, y: y, r: 200, g: 100, b: 50, a: 255) } }
        let e = SelectionMask.ellipse(width: 64, height: 64, rect: rect(8, 8, 40, 40))
        let c = SelectionClip.copy(from: s, mask: e)!
        var sawPartial = false
        for i in stride(from: 0, to: c.rgba.count, by: 4) {
            let a = c.rgba[i + 3]
            XCTAssertLessThanOrEqual(c.rgba[i], a, "premultiplied colour never exceeds alpha")
            if a > 0 && a < 255 { sawPartial = true }
        }
        XCTAssertTrue(sawPartial)
        let centre = ((16 - c.y) * c.width + (16 - c.x)) * 4
        XCTAssertEqual(c.rgba[centre + 3], 255)
    }

    func testNothingToCopy() {
        XCTAssertNil(SelectionClip.copy(from: TileStore(width: 64, height: 64), mask: nil))
        let empty = SelectionMask.rectangle(width: 300, height: 200, rect: rect(0, 0, 20, 20))
        XCTAssertNil(SelectionClip.copy(from: layer(), mask: empty))
    }

    func testPlaceReproducesTheCopyAtItsOwnPlace() {
        let s = layer()
        let c = SelectionClip.copy(from: s, mask: nil)!
        let t = TileStore(width: 300, height: 200)
        let area = SelectionClip.place(c, into: t, atX: c.x, atY: c.y)
        XCTAssertEqual(area, rect(c.x, c.y, c.x + c.width, c.y + c.height))
        XCTAssertEqual(t.snapshot(), s.snapshot())
    }

    func testPlaceIsClippedAtTheCanvasEdge() {
        let c = ClipImage(x: 0, y: 0, width: 10, height: 10, rgba: [UInt8](repeating: 255, count: 400))
        let t = TileStore(width: 64, height: 64)
        let area = SelectionClip.place(c, into: t, atX: 60, atY: -4)
        XCTAssertEqual(area, rect(60, 0, 64, 6))
        XCTAssertEqual(t.pixel(x: 63, y: 5).a, 255)
        XCTAssertEqual(t.pixel(x: 59, y: 5).a, 0)
        XCTAssertTrue(SelectionClip.place(c, into: t, atX: 200, atY: 200).isEmpty)
    }

    func testPlaceBlendsOverExistingPixels() {
        let t = TileStore(width: 16, height: 16)
        t.setPixel(x: 3, y: 3, r: 0, g: 0, b: 255, a: 255)
        let c = ClipImage(x: 0, y: 0, width: 1, height: 1, rgba: [128, 0, 0, 128])
        SelectionClip.place(c, into: t, atX: 3, atY: 3)
        let p = t.pixel(x: 3, y: 3)
        XCTAssertEqual(p.a, 255)
        XCTAssertEqual(Int(p.r), 128)
        XCTAssertEqual(Double(p.b), 127, accuracy: 1)
    }
}
