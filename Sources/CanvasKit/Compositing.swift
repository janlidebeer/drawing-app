import Foundation

/// How a layer mixes with what is under it. Raw values are what the document file stores.
public enum BlendMode: String, CaseIterable {
    case normal, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn
    case hardLight, softLight, difference, exclusion, add

    public var displayName: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .darken: return "Darken"
        case .lighten: return "Lighten"
        case .colorDodge: return "Colour Dodge"
        case .colorBurn: return "Colour Burn"
        case .hardLight: return "Hard Light"
        case .softLight: return "Soft Light"
        case .difference: return "Difference"
        case .exclusion: return "Exclusion"
        case .add: return "Add"
        }
    }

    /// Unknown or missing names (from a newer file) read as normal.
    public init(name: String) { self = BlendMode(rawValue: name) ?? .normal }

    /// The mixing function B(backdrop, source) on one colour channel, 0...1 each (W3C Compositing and Blending).
    func mix(_ cb: Float, _ cs: Float) -> Float {
        switch self {
        case .normal: return cs
        case .multiply: return cb * cs
        case .screen: return cb + cs - cb * cs
        case .overlay: return BlendMode.hardLight.mix(cs, cb)
        case .darken: return min(cb, cs)
        case .lighten: return max(cb, cs)
        case .colorDodge:
            if cb == 0 { return 0 }
            return cs >= 1 ? 1 : min(1, cb / (1 - cs))
        case .colorBurn:
            if cb >= 1 { return 1 }
            return cs <= 0 ? 0 : 1 - min(1, (1 - cb) / cs)
        case .hardLight:
            return cs <= 0.5 ? cb * 2 * cs : BlendMode.screen.mix(cb, 2 * cs - 1)
        case .softLight:
            if cs <= 0.5 { return cb - (1 - 2 * cs) * cb * (1 - cb) }
            let d: Float = cb <= 0.25 ? ((16 * cb - 12) * cb + 4) * cb : cb.squareRoot()
            return cb + (2 * cs - 1) * (d - cb)
        case .difference: return abs(cb - cs)
        case .exclusion: return cb + cs - 2 * cb * cs
        case .add: return min(1, cb + cs)
        }
    }
}

/// One layer as the compositor sees it: its pixels, how opaque it is (0...1) and how it blends.
public struct CompositeLayer {
    public let store: TileStore
    public let opacity: Double
    public let blend: BlendMode

    public init(store: TileStore, opacity: Double = 1, blend: BlendMode = .normal) {
        self.store = store
        self.opacity = opacity
        self.blend = blend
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

    /// Any blend mode, for one pixel. Premultiplied in, premultiplied out:
    /// out = src * (1 - backdropAlpha) + backdrop * (1 - srcAlpha) + srcAlpha * backdropAlpha * B(backdrop, src).
    public static func blendPixel(src: Pixel, dst: Pixel, mode: BlendMode) -> Pixel {
        if mode == .normal { return over(src: src, dst: dst) }
        if src.3 == 0 { return dst }
        if dst.3 == 0 { return src }
        let sa = Float(src.3) / 255, ba = Float(dst.3) / 255
        let sp: [Float] = [Float(src.0) / 255, Float(src.1) / 255, Float(src.2) / 255]
        let bp: [Float] = [Float(dst.0) / 255, Float(dst.1) / 255, Float(dst.2) / 255]
        var out = [UInt8](repeating: 0, count: 4)
        for i in 0..<3 {
            let v = sp[i] * (1 - ba) + bp[i] * (1 - sa) + sa * ba * mode.mix(bp[i] / ba, sp[i] / sa)
            out[i] = UInt8(min(255, max(0, Int(v * 255 + 0.5))))
        }
        let a = sa + ba - sa * ba
        out[3] = UInt8(min(255, max(0, Int(a * 255 + 0.5))))
        for i in 0..<3 where out[i] > out[3] { out[i] = out[3] }
        return (out[0], out[1], out[2], out[3])
    }

    /// Mix the pixels of `top` into `base`, as Merge Down does. Returns the tiles of `base` as they were
    /// before (an empty array = the tile did not exist), for undo.
    public static func merge(top: TileStore, opacity: Double, blend: BlendMode, into base: TileStore) -> [TileKey: [UInt8]] {
        let o = Int((min(max(opacity, 0), 1) * 255).rounded())
        if o == 0 { return [:] }
        var before: [TileKey: [UInt8]] = [:]
        for (key, tile) in top.tiles {
            if top.isAllZero(key) { continue }
            before[key] = base.tile(at: key) ?? []
            base.mutateTile(key) { dst in
                var i = 0
                while i < TileStore.bytesPerTile {
                    var src: Pixel = (tile[i], tile[i + 1], tile[i + 2], tile[i + 3])
                    if src.3 != 0 {
                        if o < 255 { src = (scaled(src.0, o), scaled(src.1, o), scaled(src.2, o), scaled(src.3, o)) }
                        if src.3 != 0 {
                            let d: Pixel = (dst[i], dst[i + 1], dst[i + 2], dst[i + 3])
                            let r = blend == .normal ? over(src: src, dst: d) : blendPixel(src: src, dst: d, mode: blend)
                            dst[i] = r.0
                            dst[i + 1] = r.1
                            dst[i + 2] = r.2
                            dst[i + 3] = r.3
                        }
                    }
                    i += 4
                }
            }
            base.removeTileIfEmpty(key)
        }
        return before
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
            if layers[i].blend == .normal {
                acc = src.3 == 255 ? src : over(src: src, dst: acc)
            } else {
                acc = blendPixel(src: src, dst: acc, mode: layers[i].blend)
            }
        }
        return acc
    }

    /// One pixel from the tiles that cover it, bottom layer first. `j` is the byte offset inside the tile.
    @inline(__always)
    private static func blend(at j: Int, tiles: [[UInt8]?], opacity: [Int], modes: [BlendMode], background: Pixel) -> Pixel {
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
            if modes[i] == .normal {
                acc = src.3 == 255 ? src : over(src: src, dst: acc)
            } else {
                acc = blendPixel(src: src, dst: acc, mode: modes[i])
            }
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
        let modes = layers.map { $0.blend }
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
                                                   opacity: opacity, modes: modes, background: bg)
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
