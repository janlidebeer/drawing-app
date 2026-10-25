import Foundation

public enum Compositing {
    /// Premultiplied source-over, integer maths. Mirrors `flatten_px` in tools/refmodel.py.
    @inline(__always)
    public static func over(src: (UInt8, UInt8, UInt8, UInt8),
                            dst: (UInt8, UInt8, UInt8, UInt8)) -> (UInt8, UInt8, UInt8, UInt8) {
        let inv = 255 - Int(src.3)
        @inline(__always) func ch(_ s: UInt8, _ d: UInt8) -> UInt8 {
            UInt8(min(255, Int(s) + (Int(d) * inv + 127) / 255))
        }
        return (ch(src.0, dst.0), ch(src.1, dst.1), ch(src.2, dst.2), ch(src.3, dst.3))
    }

    /// The layer over a background, for `rect` only, as `rect.width * rect.height * 4` bytes of
    /// premultiplied RGBA, rows top to bottom. `background` is premultiplied RGBA, or nil for transparent.
    /// This is what the screen texture and the PNG export both use, so what you see is what you export.
    public static func flatten(layer: TileStore,
                               background: (UInt8, UInt8, UInt8, UInt8)?,
                               rect: IntRect) -> [UInt8] {
        let r = rect.intersection(IntRect(x0: 0, y0: 0, x1: layer.width, y1: layer.height))
        if r.isEmpty { return [] }
        let bg = background ?? (0, 0, 0, 0)
        var out = [UInt8](repeating: 0, count: r.width * r.height * 4)
        let s = TileStore.tileSize
        for y in r.y0..<r.y1 {
            var o = (y - r.y0) * r.width * 4
            for x in r.x0..<r.x1 {
                var src: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0)
                if let t = layer.tiles[TileKey(x / s, y / s)] {
                    let i = ((y % s) * s + (x % s)) * 4
                    src = (t[i], t[i + 1], t[i + 2], t[i + 3])
                }
                let p = src.3 == 0 ? bg : (src.3 == 255 ? src : over(src: src, dst: bg))
                out[o] = p.0
                out[o + 1] = p.1
                out[o + 2] = p.2
                out[o + 3] = p.3
                o += 4
            }
        }
        return out
    }

    public static func flattenAll(layer: TileStore, background: (UInt8, UInt8, UInt8, UInt8)?) -> [UInt8] {
        flatten(layer: layer, background: background,
                rect: IntRect(x0: 0, y0: 0, x1: layer.width, y1: layer.height))
    }
}
