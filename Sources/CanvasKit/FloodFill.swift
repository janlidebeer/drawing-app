import Foundation

/// Paint-bucket fill on one layer (features.csv, "ColorDrop flood fill with threshold").
///
/// Starts at one pixel and fills every connected pixel whose four channels are each within `tolerance`
/// (0...255) of the starting pixel. It looks at the layer's own pixels only. A layer that is still empty
/// is all one region, so a click fills the whole layer.
///
/// The fill is a hard edge, with no anti-aliasing. Fill gaps and a reference layer are not done yet.
public enum FloodFill {
    public struct Result {
        /// The tiles as they were before the fill (an empty array = the tile did not exist). For `UndoHistory`.
        public let before: [TileKey: [UInt8]]
        /// The pixel area that changed.
        public let rect: IntRect
        public let pixelCount: Int
    }

    /// Returns nil when the point is outside the canvas or the fill would change nothing.
    public static func fill(layer: TileStore, x: Int, y: Int,
                            color: (r: UInt8, g: UInt8, b: UInt8), tolerance: Int,
                            alphaLock: Bool = false, mask: SelectionMask? = nil) -> Result? {
        let w = layer.width, h = layer.height
        guard x >= 0, y >= 0, x < w, y < h else { return nil }
        let tol = max(0, min(255, tolerance))
        let flat = flatten(layer)
        // Pixels outside the selection act as walls, so the fill stops at the selection edge.
        let md: [UInt8]? = (mask != nil && mask!.width == w && mask!.height == h) ? mask!.data : nil
        if let md = md, md[y * w + x] < 128 { return nil }

        let seed = (y * w + x) * 4
        let t0 = Int(flat[seed]), t1 = Int(flat[seed + 1]), t2 = Int(flat[seed + 2]), t3 = Int(flat[seed + 3])

        func matches(_ i: Int) -> Bool {
            if let md = md, md[i] < 128 { return false }
            let o = i * 4
            return abs(Int(flat[o]) - t0) <= tol && abs(Int(flat[o + 1]) - t1) <= tol
                && abs(Int(flat[o + 2]) - t2) <= tol && abs(Int(flat[o + 3]) - t3) <= tol
        }

        var filled = [Bool](repeating: false, count: w * h)
        var stack = [y * w + x]
        var minX = x, maxX = x, minY = y, maxY = y
        var count = 0
        var changed = false

        while let idx = stack.popLast() {
            if filled[idx] || !matches(idx) { continue }
            let sy = idx / w
            let row = sy * w
            var lx = idx % w
            var rx = lx
            while lx > 0 && !filled[row + lx - 1] && matches(row + lx - 1) { lx -= 1 }
            while rx < w - 1 && !filled[row + rx + 1] && matches(row + rx + 1) { rx += 1 }

            for cx in lx...rx {
                filled[row + cx] = true
                let o = (row + cx) * 4
                if alphaLock {
                    if flat[o + 3] != 0 { changed = true }
                } else if flat[o] != color.r || flat[o + 1] != color.g || flat[o + 2] != color.b || flat[o + 3] != 255 {
                    changed = true
                }
            }
            count += rx - lx + 1
            minX = min(minX, lx); maxX = max(maxX, rx)
            minY = min(minY, sy); maxY = max(maxY, sy)

            for ny in [sy - 1, sy + 1] where ny >= 0 && ny < h {
                var inSpan = false
                for cx in lx...rx {
                    let ni = ny * w + cx
                    let ok = !filled[ni] && matches(ni)
                    if ok && !inSpan {
                        stack.append(ni)
                        inSpan = true
                    } else if !ok {
                        inSpan = false
                    }
                }
            }
        }
        if !changed { return nil }

        let region = IntRect(x0: minX, y0: minY, x1: maxX + 1, y1: maxY + 1)
        let ts = TileStore.tileSize
        var before: [TileKey: [UInt8]] = [:]
        for key in layer.tileKeys(covering: region) {
            let tr = layer.rect(of: key).intersection(region)
            var any = false
            scan: for yy in tr.y0..<tr.y1 {
                for xx in tr.x0..<tr.x1 where filled[yy * w + xx] {
                    any = true
                    break scan
                }
            }
            if !any { continue }
            before[key] = layer.tile(at: key) ?? []
            layer.mutateTile(key) { px in
                for yy in tr.y0..<tr.y1 {
                    for xx in tr.x0..<tr.x1 where filled[yy * w + xx] {
                        let o = ((yy % ts) * ts + (xx % ts)) * 4
                        if alphaLock {
                            let a = Int(px[o + 3])
                            if a == 0 { continue }
                            px[o] = UInt8((Int(color.r) * a + 127) / 255)
                            px[o + 1] = UInt8((Int(color.g) * a + 127) / 255)
                            px[o + 2] = UInt8((Int(color.b) * a + 127) / 255)
                            continue
                        }
                        px[o] = color.r
                        px[o + 1] = color.g
                        px[o + 2] = color.b
                        px[o + 3] = 255
                    }
                }
            }
        }
        return Result(before: before, rect: region, pixelCount: count)
    }

    /// The whole layer as one flat RGBA array, row by row.
    private static func flatten(_ layer: TileStore) -> [UInt8] {
        let w = layer.width, h = layer.height, ts = TileStore.tileSize
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for (key, tile) in layer.tiles {
            let r = layer.rect(of: key)
            if r.isEmpty { continue }
            let n = r.width * 4
            for yy in r.y0..<r.y1 {
                let src = (yy - key.y * ts) * ts * 4
                let dst = (yy * w + r.x0) * 4
                out.replaceSubrange(dst..<(dst + n), with: tile[src..<(src + n)])
            }
        }
        return out
    }
}
