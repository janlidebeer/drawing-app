import Foundation

/// One layer as the compositor sees it: its pixels and how opaque it is (0...1). Blend modes other than
/// normal are milestone 2c.
public struct CompositeLayer {
    public let store: TileStore
    public let opacity: Double

    public init(store: TileStore, opacity: Double = 1) {
        self.store = store
        self.opacity = opacity
    }
}

public enum Compositing {
    public typealias Pixel = (UInt8, UInt8, UInt8, UInt8)

    /// Premultiplied source-over, integer maths. Mirrors `flatten_px` in tools/refmodel.py.
    @inline(__always)
    public static func over(src: Pixel, dst: Pixel) -> Pixel {
        let inv = 255 - Int(src.3)
        @inline(__always) func ch(_ s: UInt8, _ d: UInt8) -> UInt8 {
            UInt8(min(255, Int(s) + (Int(d) * inv + 127) / 255))
        }
        return (ch(src.0, dst.0), ch(src.1, dst.1), ch(src.2, dst.2), ch(src.3, dst.3))
    }

    @inline(__always)
    private static func scaled(_ v: UInt8, _ o: Int) -> UInt8 {
        UInt8((Int(v) * o + 127) / 255)
    }

    /// 0...1 opacity as 0...255.
    private static func opacity255(_ layers: [CompositeLayer]) -> [Int] {
        layers.map { Int((min(max($0.opacity, 0), 1) * 255).rounded()) }
    }

    /// One pixel of the whole stack: layers bottom to top over the background.
    @inline(__always)
    private static func composite(x: Int, y: Int, layers: [CompositeLayer], opacity: [Int], background: Pixel) -> Pixel {
        let s = TileStore.tileSize
        var acc = background
        for i in 0..<layers.count {
            let o = opacity[i]
            if o == 0 { continue }
            guard let t = layers[i].store.tiles[TileKey(x / s, y / s)] else { continue }
            let j = ((y % s) * s + (x % s)) * 4
            var src: Pixel = (t[j], t[j + 1], t[j + 2], t[j + 3])
            if src.3 == 0 { continue }
            if o < 255 {
                src = (scaled(src.0, o), scaled(src.1, o), scaled(src.2, o), scaled(src.3, o))
                if src.3 == 0 { continue }
            }
            acc = src.3 == 255 ? src : over(src: src, dst: acc)
        }
        return acc
    }

    /// One pixel from the tiles that cover it, bottom layer first. `j` is the byte offset inside the tile.
    @inline(__always)
    private static func blend(at j: Int, tiles: [[UInt8]?], opacity: [Int], background: Pixel) -> Pixel {
        var acc = background
        for i in 0..<tiles.count {
            guard let t = tiles[i] else { continue }
            let o = opacity[i]
            var src: Pixel = (t[j], t[j + 1], t[j + 2], t[j + 3])
            if src.3 == 0 { continue }
            if o < 255 {
                src = (scaled(src.0, o), scaled(src.1, o), scaled(src.2, o), scaled(src.3, o))
                if src.3 == 0 { continue }
            }
            acc = src.3 == 255 ? src : over(src: src, dst: acc)
        }
        return acc
    }

    /// The layers over a background, for `rect` only, as `rect.width * rect.height * 4` bytes of
    /// premultiplied RGBA, rows top to bottom. `background` is premultiplied RGBA, or nil for transparent.
    /// This is what the screen texture and the PNG export both use, so what you see is what you export.
    /// All layers must be the same size.
    ///
    /// Works one tile at a time: each layer's tile is looked up once per tile, not once per pixel, which is
    /// what keeps drawing responsive with several layers and a large brush.
    public static func flatten(layers: [CompositeLayer], background: Pixel?, rect: IntRect) -> [UInt8] {
        guard let first = layers.first else { return [] }
        let r = rect.intersection(IntRect(x0: 0, y0: 0, x1: first.store.width, y1: first.store.height))
        if r.isEmpty { return [] }
        let bg = background ?? (0, 0, 0, 0)
        let opacity = opacity255(layers)
        let s = TileStore.tileSize
        let stride = r.width * 4
        var out = [UInt8](repeating: 0, count: r.width * r.height * 4)
        for ty in (r.y0 / s)...((r.y1 - 1) / s) {
            for tx in (r.x0 / s)...((r.x1 - 1) / s) {
                let key = TileKey(tx, ty)
                let tiles: [[UInt8]?] = layers.indices.map { opacity[$0] == 0 ? nil : layers[$0].store.tiles[key] }
                let x0 = max(r.x0, tx * s), x1 = min(r.x1, (tx + 1) * s)
                let y0 = max(r.y0, ty * s), y1 = min(r.y1, (ty + 1) * s)
                let empty = tiles.allSatisfy { $0 == nil }
                for y in y0..<y1 {
                    var o = (y - r.y0) * stride + (x0 - r.x0) * 4
                    let rowBase = (y - ty * s) * s
                    for x in x0..<x1 {
                        let p = empty ? bg : blend(at: (rowBase + (x - tx * s)) * 4, tiles: tiles,
                                                   opacity: opacity, background: bg)
                        out[o] = p.0
                        out[o + 1] = p.1
                        out[o + 2] = p.2
                        out[o + 3] = p.3
                        o += 4
                    }
                }
            }
        }
        return out
    }

    public static func flattenAll(layers: [CompositeLayer], background: Pixel?) -> [UInt8] {
        guard let first = layers.first else { return [] }
        return flatten(layers: layers, background: background,
                       rect: IntRect(x0: 0, y0: 0, x1: first.store.width, y1: first.store.height))
    }

    // Single-layer forms, kept for the tests and callers that have one layer.

    public static func flatten(layer: TileStore, background: Pixel?, rect: IntRect) -> [UInt8] {
        flatten(layers: [CompositeLayer(store: layer)], background: background, rect: rect)
    }

    public static func flattenAll(layer: TileStore, background: Pixel?) -> [UInt8] {
        flattenAll(layers: [CompositeLayer(store: layer)], background: background)
    }

    /// A small picture of the whole canvas for the Gallery: the longest side is at most `maxDimension`
    /// pixels. Each thumbnail pixel averages a 4 x 4 grid of source pixels, so it is cheap even for a
    /// 4096 x 4096 canvas. Premultiplied RGBA, rows top to bottom.
    public static func thumbnail(layers: [CompositeLayer], background: Pixel?,
                                 maxDimension: Int) -> (width: Int, height: Int, bytes: [UInt8]) {
        guard let first = layers.first, maxDimension > 0 else { return (0, 0, []) }
        let w = first.store.width
        let h = first.store.height
        let longest = max(w, h)
        let scale = longest > maxDimension ? Double(longest) / Double(maxDimension) : 1
        let tw = max(1, Int((Double(w) / scale).rounded()))
        let th = max(1, Int((Double(h) / scale).rounded()))
        let bg = background ?? (0, 0, 0, 0)
        let opacity = opacity255(layers)
        let grid = 4
        var out = [UInt8](repeating: 0, count: tw * th * 4)
        for ty in 0..<th {
            let y0 = ty * h / th
            let y1 = max(y0 + 1, (ty + 1) * h / th)
            for tx in 0..<tw {
                let x0 = tx * w / tw
                let x1 = max(x0 + 1, (tx + 1) * w / tw)
                var r = 0, g = 0, b = 0, a = 0, n = 0
                for sy in 0..<grid {
                    let y = min(h - 1, y0 + sy * (y1 - y0) / grid)
                    for sx in 0..<grid {
                        let x = min(w - 1, x0 + sx * (x1 - x0) / grid)
                        let p = composite(x: x, y: y, layers: layers, opacity: opacity, background: bg)
                        r += Int(p.0)
                        g += Int(p.1)
                        b += Int(p.2)
                        a += Int(p.3)
                        n += 1
                    }
                }
                let o = (ty * tw + tx) * 4
                out[o] = UInt8((r + n / 2) / n)
                out[o + 1] = UInt8((g + n / 2) / n)
                out[o + 2] = UInt8((b + n / 2) / n)
                out[o + 3] = UInt8((a + n / 2) / n)
            }
        }
        return (tw, th, out)
    }
}
