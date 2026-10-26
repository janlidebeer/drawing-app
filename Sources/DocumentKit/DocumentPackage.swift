import Foundation
import CanvasKit

public enum PackageError: Error, LocalizedError, Equatable {
    case missingManifest
    case unreadableManifest
    case newerFormat(Int)
    case corruptTile(String)
    case missingLayerStore(String)

    public var errorDescription: String? {
        switch self {
        case .missingManifest:
            return "This isn't an artwork file. It has no manifest."
        case .unreadableManifest:
            return "This artwork's manifest can't be read. The file may be damaged."
        case .newerFormat(let v):
            return "This artwork was saved by a newer version of the app (format \(v)). Update the app to open it."
        case .corruptTile(let name):
            return "Part of this artwork (tile \(name)) is missing or damaged."
        case .missingLayerStore(let id):
            return "Internal error: no pixels were supplied for layer \(id)."
        }
    }
}

/// An artwork on disk is a folder:
///
///     MyArt.artpkg/
///       manifest.json
///       layers/<layer-id>/<x>_<y>.<generation>.tile
///
/// Saving is crash-safe because nothing that the current manifest points at is ever overwritten:
///  1. every changed tile is written to a NEW file name (the layer's next generation number);
///  2. manifest.json is replaced atomically. This is the commit point;
///  3. only then are tile files the new manifest no longer references deleted.
/// If the app dies before step 2, the old manifest and the old tiles are untouched. If it dies between 2
/// and 3, the artwork is fine and the next save deletes the leftovers.
public enum DocumentPackage {
    public static let manifestName = "manifest.json"

    /// Save the tiles in `dirty` (all non-empty tiles on a first save) and commit. Returns the committed
    /// manifest. The caller must replace its own manifest with the returned one only on success.
    public static func write(manifest: Manifest,
                             layers: [String: TileStore],
                             dirty: [String: Set<TileKey>],
                             to url: URL) throws -> Manifest {
        let fm = FileManager.default
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        var next = manifest

        for index in next.layers.indices {
            let id = next.layers[index].id
            guard let store = layers[id] else { throw PackageError.missingLayerStore(id) }
            let dir = url.appendingPathComponent("layers", isDirectory: true).appendingPathComponent(id, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)

            let generation = next.layers[index].generation + 1
            var tiles = next.layers[index].tiles
            for key in dirty[id] ?? [] {
                let name = Manifest.tileName((key.x, key.y))
                if let pixels = store.tile(at: key), !store.isAllZero(key) {
                    let file = dir.appendingPathComponent("\(name).\(generation).tile")
                    try TileCodec.encode(pixels).write(to: file, options: .atomic)
                    tiles[name] = generation
                } else {
                    tiles[name] = nil
                }
            }
            next.layers[index].generation = generation
            next.layers[index].tiles = tiles
        }

        next.modifiedAt = Manifest.timestamp()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(next).write(to: url.appendingPathComponent(manifestName), options: .atomic)

        // Commit done. Clean up files the new manifest does not reference. Failures here are harmless.
        for layer in next.layers {
            let dir = url.appendingPathComponent("layers", isDirectory: true).appendingPathComponent(layer.id, isDirectory: true)
            let files = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            for file in files {
                let parts = file.split(separator: ".").map(String.init)   // "x_y", "gen", "tile"
                if parts.count == 3, parts[2] == "tile", let gen = Int(parts[1]), layer.tiles[parts[0]] == gen { continue }
                try? fm.removeItem(at: dir.appendingPathComponent(file))
            }
        }

        // Layers that were deleted since the last save: their folders are no longer referenced.
        let layersRoot = url.appendingPathComponent("layers", isDirectory: true)
        let known = Set(next.layers.map { $0.id })
        for name in (try? fm.contentsOfDirectory(atPath: layersRoot.path)) ?? [] where !known.contains(name) {
            try? fm.removeItem(at: layersRoot.appendingPathComponent(name, isDirectory: true))
        }
        return next
    }

    public static let thumbnailName = "thumbnail.png"

    /// A small PNG of the artwork, saved inside the package for the Gallery. It is not part of the commit
    /// protocol: if it is missing or old, the Gallery just shows a placeholder or an older picture.
    public static func writeThumbnail(layers: [CompositeLayer],
                                      background: (UInt8, UInt8, UInt8, UInt8)?,
                                      to url: URL, maxDimension: Int = 256) throws {
        let t = Compositing.thumbnail(layers: layers, background: background, maxDimension: maxDimension)
        if t.width == 0 { return }
        let data = try PNGExporter.pngData(rgba: t.bytes, width: t.width, height: t.height)
        try data.write(to: url.appendingPathComponent(thumbnailName), options: .atomic)
    }

    public static func read(from url: URL) throws -> (manifest: Manifest, layers: [String: TileStore]) {
        let manifestURL = url.appendingPathComponent(manifestName)
        guard let data = try? Data(contentsOf: manifestURL) else { throw PackageError.missingManifest }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { throw PackageError.unreadableManifest }
        if manifest.formatVersion > Manifest.currentFormatVersion { throw PackageError.newerFormat(manifest.formatVersion) }

        var stores: [String: TileStore] = [:]
        for layer in manifest.layers {
            let store = TileStore(width: manifest.canvas.width, height: manifest.canvas.height)
            let dir = url.appendingPathComponent("layers", isDirectory: true).appendingPathComponent(layer.id, isDirectory: true)
            for (name, generation) in layer.tiles {
                guard let k = Manifest.parseTileName(name) else { throw PackageError.corruptTile(name) }
                let key = TileKey(k.x, k.y)
                guard store.isValid(key),
                      let data = try? Data(contentsOf: dir.appendingPathComponent("\(name).\(generation).tile")),
                      let pixels = TileCodec.decode(data) else { throw PackageError.corruptTile(name) }
                store.setTile(key, pixels)
            }
            stores[layer.id] = store
        }
        return (manifest, stores)
    }
}
