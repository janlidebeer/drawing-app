import Foundation

/// Pixels copied out of a layer: a tight rectangle of premultiplied RGBA, remembering where it came from.
public struct ClipImage: Equatable {
    /// Top left corner in the canvas it was copied from.
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    /// Premultiplied RGBA, rows top to bottom, in the canvas colour space.
    public let rgba: [UInt8]

    public init(x: Int, y: Int, width: Int, height: Int, rgba: [UInt8]) {
        precondition(width > 0 && height > 0 && rgba.count == width * height * 4)
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.rgba = rgba
    }
}

/// Copying selected pixels out of a layer and laying a copy back down.
public enum SelectionClip {
    /// The selected pixels of `layer`, cropped to the smallest rectangle that holds any colour. A partly selected
    /// pixel (an ellipse edge) comes out partly see-through. Nil when no selected pixel has any colour.
    /// With no mask, the layer's whole content.
    public static func copy(from layer: TileStore, mask: SelectionMask?) -> ClipImage? {
        let ts = TileStore.tileSize
        var content = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
        for key in layer.tiles.keys where !layer.isAllZero(key) { content = content.union(layer.rect(of: key)) }
        let usable: SelectionMask? = (mask != nil && mask!.width == layer.width && mask!.height == layer.height) ? mask : nil
        let wanted = usable?.bounds ?? IntRect(x0: 0, y0: 0, x1: layer.width, y1: layer.height)
        let b = wanted.intersection(content)
        if b.isEmpty { return nil }

        var buffer = [UInt8](repeating: 0, count: b.width * b.height * 4)
        var tight = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
        let maskData = usable?.data
        let lw = layer.width
        for key in layer.tileKeys(covering: b) {
            guard let tile = layer.tile(at: key) else { continue }
            let region = layer.rect(of: key).intersection(b)
            for y in region.y0..<region.y1 {
                for x in region.x0..<region.x1 {
                    let m = maskData.map { Int($0[y * lw + x]) } ?? 255
                    if m == 0 { continue }
                    let o = ((y % ts) * ts + (x % ts)) * 4
                    if (tile[o] | tile[o + 1] | tile[o + 2] | tile[o + 3]) == 0 { continue }
                    let d = ((y - b.y0) * b.width + (x - b.x0)) * 4
                    for ch in 0..<4 { buffer[d + ch] = UInt8((Int(tile[o + ch]) * m + 127) / 255) }
                    if (buffer[d] | buffer[d + 1] | buffer[d + 2] | buffer[d + 3]) != 0 {
                        tight = tight.union(IntRect(x0: x, y0: y, x1: x + 1, y1: y + 1))
                    }
                }
            }
        }
        if tight.isEmpty { return nil }
        var out = [UInt8](repeating: 0, count: tight.width * tight.height * 4)
        for y in 0..<tight.height {
            let src = ((tight.y0 - b.y0 + y) * b.width + (tight.x0 - b.x0)) * 4
            out.replaceSubrange((y * tight.width * 4)..<((y + 1) * tight.width * 4), with: buffer[src..<(src + tight.width * 4)])
        }
        return ClipImage(x: tight.x0, y: tight.y0, width: tight.width, height: tight.height, rgba: out)
    }

    /// Lay the clip onto `store` with its top left corner at `atX`, `atY`, over what is there. Whatever falls
    /// outside the canvas is dropped. Returns the canvas area that was written (empty if none).
    @discardableResult
    public static func place(_ clip: ClipImage, into store: TileStore, atX: Int, atY: Int) -> IntRect {
        let area = IntRect(x0: atX, y0: atY, x1: atX + clip.width, y1: atY + clip.height)
            .intersection(IntRect(x0: 0, y0: 0, x1: store.width, y1: store.height))
        if area.isEmpty { return area }
        let ts = TileStore.tileSize
        for key in store.tileKeys(covering: area) {
            let region = store.rect(of: key).intersection(area)
            store.mutateTile(key) { tile in
                for y in region.y0..<region.y1 {
                    for x in region.x0..<region.x1 {
                        let s = ((y - atY) * clip.width + (x - atX)) * 4
                        let sa = Int(clip.rgba[s + 3])
                        if sa == 0 && (clip.rgba[s] | clip.rgba[s + 1] | clip.rgba[s + 2]) == 0 { continue }
                        let o = ((y % ts) * ts + (x % ts)) * 4
                        if sa == 255 {
                            for ch in 0..<4 { tile[o + ch] = clip.rgba[s + ch] }
                        } else {
                            let inv = 255 - sa
                            for ch in 0..<4 {
                                tile[o + ch] = UInt8(min(255, Int(clip.rgba[s + ch]) + (Int(tile[o + ch]) * inv + 127) / 255))
                            }
                        }
                    }
                }
            }
            store.removeTileIfEmpty(key)
        }
        return area
    }
}
