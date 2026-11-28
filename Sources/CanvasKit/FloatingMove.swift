import Foundation

/// Moves the selected pixels of one layer while the pointer drags, and puts everything back if the drag is
/// cancelled or returns to where it started.
///
/// On creation the selected pixels are copied out ("lifted"); the layer itself is not touched until the first
/// real move. After that, every `move` rebuilds only the tiles the lifted pixels left and the tiles they now
/// cover: each is reset to the layer without the lifted pixels, and the lifted pixels are laid over it. So
/// dragging across other artwork and back never damages it. A partly selected pixel (an ellipse edge) is
/// split between the lifted copy and what stays behind.
///
/// Pixels dragged off the canvas are lost when the move ends (they stay lifted while the drag goes on).
public final class FloatingMove {
    public let layer: TileStore
    /// Where the lifted pixels started: the selection's bounds, limited to where the layer has pixels.
    public let bounds: IntRect
    /// How far the lifted pixels are from where they started, in whole pixels.
    public private(set) var offset: (dx: Int, dy: Int) = (0, 0)

    private let bw: Int
    private var lifted: [UInt8] = []
    /// Tiles that held selected pixels, as they look with those pixels taken out.
    private var holeBase: [TileKey: [UInt8]] = [:]
    /// Every tile this move has changed, as it was before. Empty array = the tile did not exist.
    private var originals: [TileKey: [UInt8]] = [:]
    private var holeApplied = false

    /// Nil when there is nothing to move: no selected pixel has any colour.
    /// With no mask, the whole layer's content moves.
    public init?(layer: TileStore, mask: SelectionMask?) {
        let ts = TileStore.tileSize
        var content = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
        for key in layer.tiles.keys where !layer.isAllZero(key) { content = content.union(layer.rect(of: key)) }
        let usable: SelectionMask? = (mask != nil && mask!.width == layer.width && mask!.height == layer.height) ? mask : nil
        let wanted = usable?.bounds ?? IntRect(x0: 0, y0: 0, x1: layer.width, y1: layer.height)
        let b = wanted.intersection(content)
        if b.isEmpty { return nil }

        var buffer = [UInt8](repeating: 0, count: b.width * b.height * 4)
        var hole: [TileKey: [UInt8]] = [:]
        let maskData = usable?.data
        let lw = layer.width
        for key in layer.tileKeys(covering: b) {
            guard let tile = layer.tile(at: key) else { continue }
            let region = layer.rect(of: key).intersection(b)
            var out = tile
            var changed = false
            for y in region.y0..<region.y1 {
                for x in region.x0..<region.x1 {
                    let m = maskData.map { Int($0[y * lw + x]) } ?? 255
                    if m == 0 { continue }
                    let o = ((y % ts) * ts + (x % ts)) * 4
                    if (tile[o] | tile[o + 1] | tile[o + 2] | tile[o + 3]) == 0 { continue }
                    let d = ((y - b.y0) * b.width + (x - b.x0)) * 4
                    for ch in 0..<4 {
                        let v = Int(tile[o + ch])
                        buffer[d + ch] = UInt8((v * m + 127) / 255)
                        out[o + ch] = UInt8((v * (255 - m) + 127) / 255)
                    }
                    changed = true
                }
            }
            if changed { hole[key] = out }
        }
        if hole.isEmpty { return nil }
        self.layer = layer
        self.bounds = b
        self.bw = b.width
        self.lifted = buffer
        self.holeBase = hole
    }

    private var canvas: IntRect { IntRect(x0: 0, y0: 0, x1: layer.width, y1: layer.height) }

    private func placement(_ off: (dx: Int, dy: Int)) -> IntRect {
        IntRect(x0: bounds.x0 + off.dx, y0: bounds.y0 + off.dy, x1: bounds.x1 + off.dx, y1: bounds.y1 + off.dy)
    }

    private func remember(_ key: TileKey) {
        if originals[key] == nil { originals[key] = layer.tile(at: key) ?? [] }
    }

    private func applyHole() {
        for (key, tile) in holeBase {
            remember(key)
            layer.setTile(key, tile)
        }
        holeApplied = true
    }

    private func restoreOriginals() {
        for (key, tile) in originals { layer.setTile(key, tile) }
        holeApplied = false
    }

    /// Reset one tile to "layer without the lifted pixels", then lay the lifted pixels over it.
    private func render(_ key: TileKey, at off: (dx: Int, dy: Int)) {
        remember(key)
        layer.setTile(key, holeBase[key] ?? originals[key])
        let region = layer.rect(of: key).intersection(placement(off))
        if !region.isEmpty {
            let ts = TileStore.tileSize
            let bx = bounds.x0, by = bounds.y0, width = bw
            layer.mutateTile(key) { tile in
                for y in region.y0..<region.y1 {
                    for x in region.x0..<region.x1 {
                        let s = (((y - off.dy) - by) * width + ((x - off.dx) - bx)) * 4
                        let sa = Int(lifted[s + 3])
                        if sa == 0 { continue }
                        let o = ((y % ts) * ts + (x % ts)) * 4
                        if sa == 255 {
                            for ch in 0..<4 { tile[o + ch] = lifted[s + ch] }
                        } else {
                            let inv = 255 - sa
                            for ch in 0..<4 {
                                tile[o + ch] = UInt8(min(255, Int(lifted[s + ch]) + (Int(tile[o + ch]) * inv + 127) / 255))
                            }
                        }
                    }
                }
            }
        }
        layer.removeTileIfEmpty(key)
    }

    /// Put the lifted pixels at `dx`, `dy` from where they started. Returns the canvas area that changed.
    @discardableResult
    public func move(dx: Int, dy: Int) -> IntRect {
        let old = placement(offset)
        let new = placement((dx, dy))
        let dirty = old.union(new).union(bounds).intersection(canvas)
        if dx == 0 && dy == 0 {
            if holeApplied { restoreOriginals() }
            offset = (0, 0)
            return dirty
        }
        if !holeApplied { applyHole() }
        offset = (dx, dy)
        var keys = Set(layer.tileKeys(covering: old))
        keys.formUnion(layer.tileKeys(covering: new))
        for key in keys { render(key, at: (dx, dy)) }
        return dirty
    }

    /// Finish the move: record one undo entry for every tile that ended up different, and return those tiles.
    @discardableResult
    public func end(history: UndoHistory?) -> [TileKey] {
        var changed: [TileKey: [UInt8]] = [:]
        for (key, before) in originals where (layer.tile(at: key) ?? []) != before { changed[key] = before }
        history?.record(before: changed)
        return Array(changed.keys)
    }

    /// Put the layer back exactly as it was. Returns the canvas area that changed.
    @discardableResult
    public func cancel() -> IntRect {
        let area = bounds.union(placement(offset)).intersection(canvas)
        restoreOriginals()
        offset = (0, 0)
        return area
    }
}
