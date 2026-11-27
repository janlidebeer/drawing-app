import XCTest
@testable import CanvasKit

final class SelectionGeometryTests: XCTestCase {
    private func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> IntRect {
        IntRect(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    func testDragInEitherDirectionGivesTheSameRectangle() {
        let a = Vec2(10, 20), b = Vec2(50, 70)
        let forward = SelectionGeometry.rect(from: a, to: b, width: 128, height: 128)
        XCTAssertEqual(forward, rect(10, 20, 50, 70))
        XCTAssertEqual(SelectionGeometry.rect(from: b, to: a, width: 128, height: 128), forward)
        XCTAssertEqual(SelectionGeometry.rect(from: Vec2(50, 20), to: Vec2(10, 70), width: 128, height: 128), forward)
        XCTAssertEqual(SelectionGeometry.rect(from: Vec2(10, 70), to: Vec2(50, 20), width: 128, height: 128), forward)
    }

    func testEdgesSnapToWholePixels() {
        XCTAssertEqual(SelectionGeometry.rect(from: Vec2(10.4, 20.6), to: Vec2(49.6, 69.4), width: 128, height: 128),
                       rect(10, 21, 50, 69))
    }

    func testDragBeyondTheCanvasIsClipped() {
        XCTAssertEqual(SelectionGeometry.rect(from: Vec2(100, 100), to: Vec2(500, 500), width: 128, height: 128),
                       rect(100, 100, 128, 128))
        XCTAssertEqual(SelectionGeometry.rect(from: Vec2(-50, -50), to: Vec2(30, 30), width: 128, height: 128),
                       rect(0, 0, 30, 30))
        XCTAssertEqual(SelectionGeometry.rect(from: Vec2(-1e9, -1e9), to: Vec2(1e9, 1e9), width: 128, height: 128),
                       rect(0, 0, 128, 128))
    }

    func testRawRectKeepsWhatIsOffTheCanvas() {
        XCTAssertEqual(SelectionGeometry.rawRect(from: Vec2(-50, 20), to: Vec2(300, -10)), rect(-50, -10, 300, 20))
    }

    func testDragEntirelyOffTheCanvasIsEmpty() {
        XCTAssertTrue(SelectionGeometry.rect(from: Vec2(200, 200), to: Vec2(300, 300), width: 128, height: 128).isEmpty)
        XCTAssertTrue(SelectionGeometry.rect(from: Vec2(-80, 10), to: Vec2(-20, 60), width: 128, height: 128).isEmpty)
    }

    // Outline

    func testRectangleOutlineIsFourSides() {
        let m = SelectionMask.rectangle(width: 64, height: 64, rect: rect(10, 10, 30, 20))
        let o = m.outline()
        XCTAssertEqual(o.count, 4)
        XCTAssertTrue(o.contains(OutlineSegment(x0: 10, y0: 10, x1: 30, y1: 10)))
        XCTAssertTrue(o.contains(OutlineSegment(x0: 10, y0: 20, x1: 30, y1: 20)))
        XCTAssertTrue(o.contains(OutlineSegment(x0: 10, y0: 10, x1: 10, y1: 20)))
        XCTAssertTrue(o.contains(OutlineSegment(x0: 30, y0: 10, x1: 30, y1: 20)))
    }

    func testEllipseOutlineFollowsTheCurve() {
        let m = SelectionMask.ellipse(width: 128, height: 128, rect: rect(10, 10, 110, 70))
        let o = m.outline()
        XCTAssertGreaterThan(o.count, 20)
        for s in o {
            XCTAssertTrue(s.x0 >= 10 && s.x1 <= 110 && s.y0 >= 10 && s.y1 <= 70, "\(s)")
        }
    }

    func testOutlineOfNothingIsEmptyAndSelectAllIsTheCanvasBorder() {
        XCTAssertTrue(SelectionMask.none(width: 32, height: 32).outline().isEmpty)
        XCTAssertEqual(SelectionMask.all(width: 32, height: 32).outline().count, 4)
    }

    func testOutlineStopsAtTheLimit() {
        var data = [UInt8](repeating: 0, count: 64 * 64)
        for y in 0..<64 { for x in 0..<64 where (x + y) % 2 == 0 { data[y * 64 + x] = 255 } }
        let checker = SelectionMask(width: 64, height: 64, data: data)
        XCTAssertLessThanOrEqual(checker.outline(limit: 100).count, 100 + 64)
    }
}
