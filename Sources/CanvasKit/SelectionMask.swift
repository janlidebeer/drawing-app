import Foundation

/// How a new selection joins the one already there.
public enum SelectionCombine: Equatable {
    case replace
    case add
    case subtract
}

/// The selected part of the canvas, one byte per pixel: 0 = not selected, 255 = fully selected.
/// "No selection" is the absence of a mask, so painting without one costs nothing extra.
public struct SelectionMask: Equatable {
    public let width: Int
    public let height: Int
    public private(set) var data: [UInt8]

    public init(width: Int, height: Int, data: [UInt8]) {
        precondition(width > 0 && height > 0 && data.count == width * height)
        self.width = width
        self.height = height
        self.data = data
    }

    public static func none(width: Int, height: Int) -> SelectionMask {
        SelectionMask(width: width, height: height, data: [UInt8](repeating: 0, count: width * height))
    }

    public static func all(width: Int, height: Int) -> SelectionMask {
        SelectionMask(width: width, height: height, data: [UInt8](repeating: 255, count: width * height))
    }

    public static func rectangle(width: Int, height: Int, rect: IntRect) -> SelectionMask {
        var m = none(width: width, height: height)
        let r = rect.intersection(IntRect(x0: 0, y0: 0, x1: width, y1: height))
        if r.isEmpty { return m }
        for y in r.y0..<r.y1 {
            for x in r.x0..<r.x1 { m.data[y * width + x] = 255 }
        }
        return m
    }

    public static func ellipse(width: Int, height: Int, rect: IntRect) -> SelectionMask {
        var m = none(width: width, height: height)
        let r = rect.intersection(IntRect(x0: 0, y0: 0, x1: width, y1: height))
        if rect.isEmpty || r.isEmpty { return m }
        let cx = Double(rect.x0 + rect.x1) / 2, cy = Double(rect.y0 + rect.y1) / 2
        let rx = Double(rect.width) / 2, ry = Double(rect.height) / 2
        for y in r.y0..<r.y1 {
            for x in r.x0..<r.x1 {
                var inside = 0
                for sy in 0..<4 {
                    for sx in 0..<4 {
                        let px = (Double(x) + (Double(sx) + 0.5) / 4 - cx) / rx
                        let py = (Double(y) + (Double(sy) + 0.5) / 4 - cy) / ry
                        if px * px + py * py <= 1 { inside += 1 }
                    }
                }
                m.data[y * width + x] = UInt8(inside * 255 / 16)
            }
        }
        return m
    }

    public func value(x: Int, y: Int) -> UInt8 {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return data[y * width + x]
    }

    public var isEmpty: Bool { !data.contains { $0 != 0 } }

    public var bounds: IntRect {
        var x0 = width, y0 = height, x1 = 0, y1 = 0
        for y in 0..<height {
            for x in 0..<width where data[y * width + x] != 0 {
                x0 = min(x0, x); x1 = max(x1, x + 1)
                y0 = min(y0, y); y1 = max(y1, y + 1)
            }
        }
        if x1 <= x0 || y1 <= y0 { return IntRect(x0: 0, y0: 0, x1: 0, y1: 0) }
        return IntRect(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    public func inverted() -> SelectionMask {
        SelectionMask(width: width, height: height, data: data.map { 255 - $0 })
    }

    public func combined(with other: SelectionMask, mode: SelectionCombine) -> SelectionMask {
        if mode == .replace { return other }
        guard other.width == width, other.height == height else { return self }
        var out = data
        for i in 0..<out.count {
            let a = Int(data[i]), b = Int(other.data[i])
            if mode == .add {
                out[i] = UInt8(a + b - (a * b + 127) / 255)
            } else {
                out[i] = UInt8((a * (255 - b) + 127) / 255)
            }
        }
        return SelectionMask(width: width, height: height, data: out)
    }

    public func translated(dx: Int, dy: Int) -> SelectionMask {
        var out = [UInt8](repeating: 0, count: data.count)
        for y in 0..<height {
            let ty = y + dy
            if ty < 0 || ty >= height { continue }
            for x in 0..<width {
                let tx = x + dx
                if tx < 0 || tx >= width { continue }
                out[ty * width + tx] = data[y * width + x]
            }
        }
        return SelectionMask(width: width, height: height, data: out)
    }
}

/// A selection cropped to its bounds, for keeping in undo history without a full canvas-sized array each time.
public struct CompactSelection: Equatable {
    public let width: Int
    public let height: Int
    public let rect: IntRect
    public let data: [UInt8]

    public init(_ mask: SelectionMask) {
        width = mask.width
        height = mask.height
        let b = mask.bounds
        rect = b
        var out: [UInt8] = []
        if !b.isEmpty {
            out.reserveCapacity(b.width * b.height)
            for y in b.y0..<b.y1 {
                let row = y * mask.width
                out.append(contentsOf: mask.data[(row + b.x0)..<(row + b.x1)])
            }
        }
        data = out
    }

    public func expanded() -> SelectionMask {
        var full = [UInt8](repeating: 0, count: width * height)
        if !rect.isEmpty {
            for y in 0..<rect.height {
                let src = y * rect.width
                let dst = (rect.y0 + y) * width + rect.x0
                full.replaceSubrange(dst..<(dst + rect.width), with: data[src..<(src + rect.width)])
            }
        }
        return SelectionMask(width: width, height: height, data: full)
    }
}
