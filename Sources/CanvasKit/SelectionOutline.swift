import Foundation

/// A straight piece of the selection's edge, in canvas pixel corners (so x runs 0...width).
public struct OutlineSegment: Equatable {
    public let x0: Int
    public let y0: Int
    public let x1: Int
    public let y1: Int
    public init(x0: Int, y0: Int, x1: Int, y1: Int) {
        self.x0 = x0
        self.y0 = y0
        self.x1 = x1
        self.y1 = y1
    }
}

extension SelectionMask {
    /// The edge between selected (value 128 or more) and unselected pixels, as long horizontal and vertical
    /// runs. The edge of the canvas counts as unselected. Stops at `limit` segments.
    public func outline(limit: Int = 20_000) -> [OutlineSegment] {
        let b = bounds
        if b.isEmpty { return [] }
        var out: [OutlineSegment] = []
        func on(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && y >= 0 && x < width && y < height && data[y * width + x] >= 128
        }
        for y in b.y0...b.y1 {
            var start: Int?
            for x in b.x0..<b.x1 {
                if on(x, y - 1) != on(x, y) {
                    if start == nil { start = x }
                } else if let s = start {
                    out.append(OutlineSegment(x0: s, y0: y, x1: x, y1: y))
                    start = nil
                }
            }
            if let s = start { out.append(OutlineSegment(x0: s, y0: y, x1: b.x1, y1: y)) }
            if out.count >= limit { return out }
        }
        for x in b.x0...b.x1 {
            var start: Int?
            for y in b.y0..<b.y1 {
                if on(x - 1, y) != on(x, y) {
                    if start == nil { start = y }
                } else if let s = start {
                    out.append(OutlineSegment(x0: x, y0: s, x1: x, y1: y))
                    start = nil
                }
            }
            if let s = start { out.append(OutlineSegment(x0: x, y0: s, x1: x, y1: b.y1)) }
            if out.count >= limit { return out }
        }
        return out
    }
}

/// Turns a drag into the pixel rectangle it selects.
public enum SelectionGeometry {
    /// The pixels between two canvas points, whichever corner the drag started from, snapped to whole
    /// pixels and clipped to the canvas. Empty when the drag is entirely off the canvas.
    public static func rect(from a: Vec2, to b: Vec2, width: Int, height: Int) -> IntRect {
        rawRect(from: a, to: b).intersection(IntRect(x0: 0, y0: 0, x1: width, y1: height))
    }

    /// The same rectangle without clipping, so an ellipse dragged past the edge keeps its true shape.
    /// Absurd coordinates are limited to a million pixels.
    public static func rawRect(from a: Vec2, to b: Vec2) -> IntRect {
        func snap(_ v: Double) -> Int { Int(min(max(v.rounded(), -1_000_000), 1_000_000)) }
        return IntRect(x0: snap(min(a.x, b.x)), y0: snap(min(a.y, b.y)),
                       x1: snap(max(a.x, b.x)), y1: snap(max(a.y, b.y)))
    }
}
