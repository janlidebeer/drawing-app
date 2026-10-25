import Foundation

/// One layer's pixels: sparse 256 x 256 tiles of premultiplied RGBA, 8 bits per channel.
/// A tile that is not in the dictionary is fully transparent and costs no memory.
/// Pixel colour space is Display P3 (architecture.md, "Working pixel format").
public final class TileStore {
    public static let tileSize = 256
    public static let bytesPerPixel = 4
    public static let bytesPerTile = tileSize * tileSize * bytesPerPixel

    public let width: Int
    public let height: Int
    public private(set) var tiles: [TileKey: [UInt8]] = [:]

    public init(width: Int, height: Int) {
        precondition(width > 0 && height > 0, "canvas must be at least 1 x 1")
        self.width = width
        self.height = height
    }

    public var tileColumns: Int { (width + Self.tileSize - 1) / Self.tileSize }
    public var tileRows: Int { (height + Self.tileSize - 1) / Self.tileSize }

    public func isValid(_ key: TileKey) -> Bool {
        key.x >= 0 && key.y >= 0 && key.x < tileColumns && key.y < tileRows
    }

    /// The tile's pixel rectangle, clipped to the canvas.
    public func rect(of key: TileKey) -> IntRect {
        let s = Self.tileSize
        return IntRect(x0: key.x * s, y0: key.y * s,
                       x1: min(width, (key.x + 1) * s), y1: min(height, (key.y + 1) * s))
    }

    /// The tiles that overlap `rect` (clipped to the canvas), row by row.
    public func tileKeys(covering rect: IntRect) -> [TileKey] {
        let r = rect.intersection(IntRect(x0: 0, y0: 0, x1: width, y1: height))
        if r.isEmpty { return [] }
        let s = Self.tileSize
        var keys: [TileKey] = []
        for ty in (r.y0 / s)...((r.y1 - 1) / s) {
            for tx in (r.x0 / s)...((r.x1 - 1) / s) {
                keys.append(TileKey(tx, ty))
            }
        }
        return keys
    }

    public func tile(at key: TileKey) -> [UInt8]? { tiles[key] }

    /// Replace a tile. `nil` or an empty array removes it.
    public func setTile(_ key: TileKey, _ data: [UInt8]?) {
        guard let data = data, !data.isEmpty else {
            tiles[key] = nil
            return
        }
        precondition(data.count == Self.bytesPerTile, "a tile is exactly 256 x 256 x 4 bytes")
        tiles[key] = data
    }

    /// Change a tile in place, creating it (transparent) first if it does not exist.
    /// No copy of the 256 KB array is made.
    public func mutateTile(_ key: TileKey, _ body: (inout [UInt8]) -> Void) {
        body(&tiles[key, default: [UInt8](repeating: 0, count: Self.bytesPerTile)])
    }

    public func isAllZero(_ key: TileKey) -> Bool {
        guard let t = tiles[key] else { return true }
        return !t.contains { $0 != 0 }
    }

    public func removeTileIfEmpty(_ key: TileKey) {
        if tiles[key] != nil && isAllZero(key) { tiles[key] = nil }
    }

    public func pixel(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        guard x >= 0, y >= 0, x < width, y < height else { return (0, 0, 0, 0) }
        let s = Self.tileSize
        guard let t = tiles[TileKey(x / s, y / s)] else { return (0, 0, 0, 0) }
        let i = ((y % s) * s + (x % s)) * 4
        return (t[i], t[i + 1], t[i + 2], t[i + 3])
    }

    public func setPixel(x: Int, y: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        let s = Self.tileSize
        mutateTile(TileKey(x / s, y / s)) { t in
            let i = ((y % s) * s + (x % s)) * 4
            t[i] = r
            t[i + 1] = g
            t[i + 2] = b
            t[i + 3] = a
        }
    }

    public var nonEmptyKeys: [TileKey] {
        tiles.keys.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    }

    /// A copy of every tile, for tests and for undo comparisons.
    public func snapshot() -> [TileKey: [UInt8]] { tiles }
}
