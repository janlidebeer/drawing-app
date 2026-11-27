import Foundation
import CanvasKit

/// Draws one stroke into a layer, on the CPU. Mirrors `Stroke` in tools/refmodel.py.
///
/// How a stroke stays exact and undoable without a second display buffer:
///  - the first time a tile is touched, its pre-stroke pixels are saved (the undo snapshot);
///  - every pixel keeps a running coverage 0...1, which grows as stamps overlap;
///  - the layer pixel is always recomputed from the saved pixel and the coverage, so overlapping
///    stamps never darken a stroke past its opacity, and the layer is always showing the stroke so far.
///
/// The slice paints on the CPU and uploads dirty rectangles to the GPU (see the app target). The
/// architecture's GPU stamping is milestone 2b. Measure first-ink latency on a tablet before changing it.
public final class StrokeEngine {
    private let layer: TileStore
    private let settings: BrushSettings
    private let color: PaintColor
    private var planner: StampPlanner
    private var coverage: [TileKey: [Float]] = [:]
    private var snapshots: [TileKey: [UInt8]] = [:]
    private var smoothed: (x: Double, y: Double)?
    private var dirty = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
    public private(set) var isActive = false
    /// When set, only selected pixels change, and a partly selected pixel changes by that fraction.
    public var mask: SelectionMask?

    public init(layer: TileStore, settings: BrushSettings, color: PaintColor) {
        self.layer = layer
        self.settings = settings
        self.color = color
        self.planner = StampPlanner(settings: settings)
    }

    /// Start the stroke. Returns the pixel rectangle that changed, if any.
    @discardableResult
    public func begin(x: Double, y: Double, pressure: Double) -> IntRect? {
        isActive = true
        dirty = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
        let p = smooth(x: x, y: y)
        for s in planner.begin(x: p.x, y: p.y, pressure: pressure) { stamp(s) }
        return takeDirty()
    }

    @discardableResult
    public func append(x: Double, y: Double, pressure: Double) -> IntRect? {
        guard isActive else { return nil }
        let p = smooth(x: x, y: y)
        for s in planner.append(x: p.x, y: p.y, pressure: pressure) { stamp(s) }
        return takeDirty()
    }

    /// Finish the stroke: drop tiles the stroke left empty and record one undo entry.
    /// Returns the tiles the stroke touched, which the document must save.
    @discardableResult
    public func end(history: UndoHistory?) -> [TileKey] {
        guard isActive else { return [] }
        isActive = false
        for key in snapshots.keys { layer.removeTileIfEmpty(key) }
        // A tile the selection kept untouched needs no undo step.
        snapshots = snapshots.filter { (layer.tile(at: $0.key) ?? []) != $0.value }
        history?.record(before: snapshots)
        let touched = Array(snapshots.keys)
        snapshots.removeAll()
        coverage.removeAll()
        return touched
    }

    /// Abandon the stroke and put the layer back as it was.
    public func cancel() {
        guard isActive else { return }
        isActive = false
        for (key, saved) in snapshots { layer.setTile(key, saved) }
        snapshots.removeAll()
        coverage.removeAll()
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

    private func takeDirty() -> IntRect? {
        let d = dirty
        dirty = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
        return d.isEmpty ? nil : d
    }

    @inline(__always)
    private func smoothstep(_ t: Double) -> Double {
        let c = min(max(t, 0), 1)
        return c * c * (3 - 2 * c)
    }

    /// A stamp smaller than this breaks a diagonal line into faint dots. Thin brushes are drawn at this
    /// radius and faded by the size ratio instead. Mirrors `HAIRLINE_FLOOR` in tools/refmodel.py.
    static let hairlineFloor = 1.25

    private func stamp(_ original: Stamp) {
        let strength = min(1.0, original.radius / Self.hairlineFloor)
        let s = Stamp(x: original.x, y: original.y, radius: max(original.radius, Self.hairlineFloor))
        let box = IntRect(x0: Int((s.x - s.radius - 1).rounded(.down)),
                          y0: Int((s.y - s.radius - 1).rounded(.down)),
                          x1: Int((s.x + s.radius + 1).rounded(.up)) + 1,
                          y1: Int((s.y + s.radius + 1).rounded(.up)) + 1)
        let area = box.intersection(IntRect(x0: 0, y0: 0, x1: layer.width, y1: layer.height))
        if area.isEmpty { return }

        let ts = TileStore.tileSize
        let feather = max(1.0, s.radius * (1 - settings.hardness))
        let erase = settings.kind == .erase
        let src: [Double] = [Double(color.r), Double(color.g), Double(color.b), 255]
        let opacity = settings.opacity
        let alphaLock = settings.alphaLock
        let lw = layer.width
        let maskData: [UInt8]? = (mask != nil && mask!.width == layer.width && mask!.height == layer.height) ? mask!.data : nil

        for key in layer.tileKeys(covering: area) {
            if snapshots[key] == nil {
                snapshots[key] = layer.tile(at: key) ?? []
                coverage[key] = [Float](repeating: 0, count: ts * ts)
            }
            let region = layer.rect(of: key).intersection(area)
            let baseTile = snapshots[key] ?? []
            var touched = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)

            layer.mutateTile(key) { pixels in
                coverage[key]!.withUnsafeMutableBufferPointer { cov in
                    for y in region.y0..<region.y1 {
                        for x in region.x0..<region.x1 {
                            let dx = Double(x) + 0.5 - s.x
                            let dy = Double(y) + 0.5 - s.y
                            let d = (dx * dx + dy * dy).squareRoot()
                            let a = smoothstep((s.radius - d) / feather) * strength
                            if a <= 0 { continue }
                            var maskScale = 1.0
                            if let md = maskData {
                                let mv = md[y * lw + x]
                                if mv == 0 { continue }
                                maskScale = Double(mv) / 255
                            }

                            let li = (y % ts) * ts + (x % ts)
                            let c0 = cov[li]
                            let c1 = Float(Double(c0) + a * (1 - Double(c0)))
                            if c1 == c0 { continue }
                            cov[li] = c1

                            let aa = Double(c1) * opacity * maskScale
                            let o = li * 4
                            if alphaLock {
                                // Keep each pixel's own transparency; only its colour changes.
                                let ba = baseTile.isEmpty ? 0.0 : Double(baseTile[o + 3])
                                if ba == 0 || erase { continue }
                                for ch in 0..<3 {
                                    let base = Double(baseTile[o + ch])
                                    let v = base * (1 - aa) + src[ch] * ba / 255 * aa
                                    pixels[o + ch] = UInt8(min(255, max(0, Int(v + 0.5))))
                                }
                                touched = touched.union(IntRect(x0: x, y0: y, x1: x + 1, y1: y + 1))
                                continue
                            }
                            for ch in 0..<4 {
                                let base = baseTile.isEmpty ? 0.0 : Double(baseTile[o + ch])
                                let v = erase ? base * (1 - aa) : base * (1 - aa) + src[ch] * aa
                                pixels[o + ch] = UInt8(min(255, max(0, Int(v + 0.5))))
                            }
                            touched = touched.union(IntRect(x0: x, y0: y, x1: x + 1, y1: y + 1))
                        }
                    }
                }
            }
            dirty = dirty.union(touched)
        }
    }
}
