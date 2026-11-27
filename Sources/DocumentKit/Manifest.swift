import Foundation

/// `manifest.json`: everything about an artwork except its pixels. Written last on every save,
/// atomically, so it is the single commit point (see DocumentPackage).
public struct Manifest: Codable, Equatable {
    /// Bump when the format changes in a way an older build cannot read.
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    public var docUUID: String
    public var title: String
    public var canvas: CanvasInfo
    public var layers: [LayerInfo]
    public var tileSize: Int
    public var createdAt: String
    public var modifiedAt: String

    public struct CanvasInfo: Codable, Equatable {
        public var width: Int
        public var height: Int
        public var dpi: Double
        /// "displayP3" for now. CMYK and imported profiles come later.
        public var colorProfile: String
        /// "#RRGGBB", or nil for a transparent background.
        public var background: String?

        public init(width: Int, height: Int, dpi: Double, colorProfile: String = "displayP3", background: String?) {
            self.width = width
            self.height = height
            self.dpi = dpi
            self.colorProfile = colorProfile
            self.background = background
        }

        /// The background as premultiplied RGBA, or nil when transparent or unreadable.
        public var backgroundPremultiplied: (UInt8, UInt8, UInt8, UInt8)? {
            guard let hex = background, hex.count == 7, hex.hasPrefix("#"),
                  let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
            return (UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF), 255)
        }
    }

    public struct LayerInfo: Codable, Equatable {
        public var id: String
        public var name: String
        public var visible: Bool
        public var opacity: Double
        public var blendMode: String
        /// Painting, filling, clearing and merging onto this layer are refused.
        public var locked: Bool
        /// Painting only changes pixels that already have colour, and keeps their transparency.
        public var alphaLock: Bool
        /// Counts saves that wrote tiles. Every tile file is named with the generation it was written in.
        public var generation: Int
        /// "x_y" -> the generation of the file that holds the tile's current pixels.
        public var tiles: [String: Int]

        public init(id: String, name: String, visible: Bool = true, opacity: Double = 1,
                    blendMode: String = "normal", generation: Int = 0, tiles: [String: Int] = [:],
                    locked: Bool = false, alphaLock: Bool = false) {
            self.id = id
            self.name = name
            self.visible = visible
            self.opacity = opacity
            self.blendMode = blendMode
            self.generation = generation
            self.tiles = tiles
            self.locked = locked
            self.alphaLock = alphaLock
        }

        private enum CodingKeys: String, CodingKey {
            case id, name, visible, opacity, blendMode, generation, tiles, locked, alphaLock
        }

        /// Files saved before locks existed have no `locked` or `alphaLock`; they open as unlocked.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            visible = try c.decode(Bool.self, forKey: .visible)
            opacity = try c.decode(Double.self, forKey: .opacity)
            blendMode = try c.decode(String.self, forKey: .blendMode)
            generation = try c.decode(Int.self, forKey: .generation)
            tiles = try c.decode([String: Int].self, forKey: .tiles)
            locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
            alphaLock = try c.decodeIfPresent(Bool.self, forKey: .alphaLock) ?? false
        }
    }

    public init(formatVersion: Int = Manifest.currentFormatVersion, docUUID: String, title: String,
                canvas: CanvasInfo, layers: [LayerInfo], tileSize: Int = 256,
                createdAt: String, modifiedAt: String) {
        self.formatVersion = formatVersion
        self.docUUID = docUUID
        self.title = title
        self.canvas = canvas
        self.layers = layers
        self.tileSize = tileSize
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    public static func timestamp(_ date: Date = Date()) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// A new artwork with one empty layer.
    public static func new(title: String, width: Int, height: Int, dpi: Double, backgroundHex: String?) -> Manifest {
        let now = timestamp()
        return Manifest(
            docUUID: UUID().uuidString.lowercased(),
            title: title,
            canvas: CanvasInfo(width: width, height: height, dpi: dpi, background: backgroundHex),
            layers: [LayerInfo(id: UUID().uuidString.lowercased(), name: "Layer 1")],
            createdAt: now, modifiedAt: now)
    }

    public static func tileName(_ key: (x: Int, y: Int)) -> String { "\(key.x)_\(key.y)" }

    public static func parseTileName(_ name: String) -> (x: Int, y: Int)? {
        let parts = name.split(separator: "_")
        guard parts.count == 2, let x = Int(parts[0]), let y = Int(parts[1]), x >= 0, y >= 0 else { return nil }
        return (x, y)
    }
}
