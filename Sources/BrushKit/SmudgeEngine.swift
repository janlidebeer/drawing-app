import Foundation
import CanvasKit

/// The smudge tool: drags the pixels under the brush along the stroke, like a finger in wet paint.
///
/// The engine carries a square of colour, one value per pixel offset from the brush centre. At every stamp
/// each pixel under the brush moves toward the carried colour at its offset, and the carried colour moves
/// toward what was there. Stronger opacity carries the smear further. All maths is on premultiplied
/// channels, so a smear of a see-through area stays valid premultiplied colour.
///
/// Undo works the same way as for painting: the first time a tile is touched its pixels are saved.
public final class SmudgeEngine: StrokeDrawing {
    private let layer: TileStore
    private let settings: BrushSettings
    private var planner: StampPlanner
    private var snapshots: [TileKey: [UInt8]] = [:]
    private var smoothed: (x: Double, y: Double)?
    private var dirty = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
    /// Premultiplied RGBA as Float, `side` x `side`, centred on the brush.
    private var carry: [Float] = []
    private let reach: Int
    private var side: Int { 2 * reach + 1 }
    public private(set) var isActive = false
    /// When set, only selected pixels are smudged, scaled by how selected they are.
    public var mask: SelectionMask?

    public init(layer: TileStore, settings: BrushSettings) {
        self.layer = layer
        self.settings = settings
        self.planner = StampPlanner(settings: settings)
        self.reach = Int((0.5 * settings.size).rounded(.up)) + 2
    }

    @discardableResult
    public func begin(x: Double, y: Double, pressure: Double) -> IntRect? {
        isActive = true
        dirty = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
        let p = smooth(x: x, y: y)
        loadCarry(around: p)
        _ = planner.begin(x: p.x, y: p.y, pressure: pressure)
        return nil
    }

    @discardableResult
    public func append(x: Double, y: Double, pressure: Double) -> IntRect? {
        guard isActive else { return nil }
        let p = smooth(x: x, y: y)
        for s in planner.append(x: p.x, y: p.y, pressure: pressure) { smudge(s) }
        let d = dirty
        dirty = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
        return d.isEmpty ? nil : d
    }

    @discardableResult
    public func end(history: UndoHistory?) -> [TileKey] {
        guard isActive else { return [] }
        isActive = false
        for key in snapshots.keys { layer.removeTileIfEmpty(key) }
        snapshots = snapshots.filter { (layer.tile(at: $0.key) ?? []) != $0.value }
        history?.record(before: snapshots)
        let touched = Array(snapshots.keys)
        snapshots.removeAll()
        carry.removeAll()
        return touched
    }

    public func cancel() {
        guard isActive else { return }
        isActive = false
        for (key, saved) in snapshots { layer.setTile(key, saved) }
        snapshots.removeAll()
        carry.removeAll()
    }

    // MARK: - internals

    private func smooth(x: Double, y: Double) -> (x: Double, y: Double) {
        guard let s = smoothed, settings.smoothing > 0 else {
            smoothed = (x, y)
            return (x, y)
        }
        let k = 1 - settings.smoothing
        let out = (x: s.x + (x - s.x) * k, y: s.y + (y - s.y) * k)
        smoothed = out
        return out
    }

    /// Pick up the colour under the first position.
    private func loadCarry(around p: (x: Double, y: Double)) {
        let n = side
        carry = [Float](repeating: 0, count: n * n * 4)
        let cx = Int(p.x.rounded()), cy = Int(p.y.rounded())
        for oy in -reach...reach {
            for ox in -reach...reach {
                let px = layer.pixel(x: cx + ox, y: cy + oy)
                let i = ((oy + reach) * n + (ox + reach)) * 4
                carry[i] = Float(px.r)
                carry[i + 1] = Float(px.g)
                carry[i + 2] = Float(px.b)
                carry[i + 3] = Float(px.a)
            }
        }
    }

    @inline(__always)
    private func smoothstep(_ t: Double) -> Double {
        let c = min(max(t, 0), 1)
        return c * c * (3 - 2 * c)
    }

    private func smudge(_ s: Stamp) {
        let box = IntRect(x0: Int((s.x - s.radius - 1).rounded(.down)),
                          y0: Int((s.y - s.radius - 1).rounded(.down)),
                          x1: Int((s.x + s.radius + 1).rounded(.up)) + 1,
                          y1: Int((s.y + s.radius + 1).rounded(.up)) + 1)
        let area = box.intersection(IntRect(x0: 0, y0: 0, x1: layer.width, y1: layer.height))
        if area.isEmpty { return }

        let ts = TileStore.tileSize
        let n = side
        let reach = self.reach
        let cx = Int(s.x.rounded()), cy = Int(s.y.rounded())
        let feather = max(1.0, s.radius * (1 - settings.hardness))
        let strength = Float(0.3 * min(1, max(0.01, settings.opacity)))
        let hold = Float(0.6 + 0.3 * min(1, max(0, settings.opacity)))
        let alphaLock = settings.alphaLock
        var mixed = [Float](repeating: 0, count: 4)
        let lw = layer.width
        let maskData: [UInt8]? = (mask != nil && mask!.width == layer.width && mask!.height == layer.height) ? mask!.data : nil

        for key in layer.tileKeys(covering: area) {
            if snapshots[key] == nil { snapshots[key] = layer.tile(at: key) ?? [] }
            let region = layer.rect(of: key).intersection(area)
            var touched = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)

            layer.mutateTile(key) { pixels in
                for y in region.y0..<region.y1 {
                    for x in region.x0..<region.x1 {
                        let dx = Double(x) + 0.5 - s.x
                        let dy = Double(y) + 0.5 - s.y
                        let d = (dx * dx + dy * dy).squareRoot()
                        var f = Float(smoothstep((s.radius - d) / feather))
                        if f <= 0 { continue }
                        if let md = maskData {
                            let mv = md[y * lw + x]
                            if mv == 0 { continue }
                            f *= Float(mv) / 255
                        }
                        let ox = x - cx, oy = y - cy
                        if abs(ox) > reach || abs(oy) > reach { continue }

                        let bi = ((oy + reach) * n + (ox + reach)) * 4
                        let li = ((y % ts) * ts + (x % ts)) * 4
                        let w = f * strength
                        let pick = f * (1 - hold)
                        if alphaLock {
                            let oa = pixels[li + 3]
                            if oa == 0 { continue }
                            for ch in 0..<4 {
                                let old = Float(pixels[li + ch])
                                let c = carry[bi + ch]
                                mixed[ch] = old * (1 - w) + c * w
                                carry[bi + ch] = c * (1 - pick) + old * pick
                            }
                            for ch in 0..<3 {
                                let straight = mixed[3] > 0.5 ? min(1, mixed[ch] / mixed[3]) : Float(pixels[li + ch]) / Float(oa)
                                pixels[li + ch] = UInt8(min(255, max(0, Int(straight * Float(oa) + 0.5))))
                            }
                            touched = touched.union(IntRect(x0: x, y0: y, x1: x + 1, y1: y + 1))
                            continue
                        }
                        for ch in 0..<4 {
                            let old = Float(pixels[li + ch])
                            let c = carry[bi + ch]
                            let v = old * (1 - w) + c * w
                            pixels[li + ch] = UInt8(min(255, max(0, Int(v + 0.5))))
                            carry[bi + ch] = c * (1 - pick) + old * pick
                        }
                        touched = touched.union(IntRect(x0: x, y0: y, x1: x + 1, y1: y + 1))
                    }
                }
            }
            dirty = dirty.union(touched)
        }
    }
}
