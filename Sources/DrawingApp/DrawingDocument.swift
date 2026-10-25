import Foundation
import CanvasKit
import BrushKit
import DocumentKit

enum Tool {
    case paint
    case erase
}

struct CanvasPreset: Equatable {
    let name: String
    let width: Int
    let height: Int
    let dpi: Double

    static let square2048 = CanvasPreset(name: "Square, 2048 px", width: 2048, height: 2048, dpi: 144)
    /// Included so the 4096 x 4096 smoothness check in architecture.md can be run.
    static let square4096 = CanvasPreset(name: "Square, 4096 px (large)", width: 4096, height: 4096, dpi: 144)
    static let all = [square2048, square4096]
}

/// One open artwork: its pixels, its undo history and what has changed since the last save.
/// The slice has a single layer, so there is one tile store.
final class DrawingDocument {
    let url: URL
    private(set) var manifest: Manifest
    let layer: TileStore
    let layerID: String
    let history = UndoHistory(limit: 250)

    var tool: Tool = .paint
    var brushSize: Double = 14
    var color = PaintColor(r: 28, g: 28, b: 28)

    private var dirty = Set<TileKey>()
    private var engine: StrokeEngine?
    private(set) var isEdited = false

    private init(url: URL, manifest: Manifest, layer: TileStore, layerID: String) {
        self.url = url
        self.manifest = manifest
        self.layer = layer
        self.layerID = layerID
    }

    // MARK: create, open

    /// A new, empty artwork written to disk straight away, so it exists in the Gallery and autosave can follow.
    static func create(title: String, preset: CanvasPreset, at url: URL) throws -> DrawingDocument {
        let manifest = Manifest.new(title: title, width: preset.width, height: preset.height,
                                    dpi: preset.dpi, backgroundHex: "#FFFFFF")
        let id = manifest.layers[0].id
        let doc = DrawingDocument(url: url, manifest: manifest,
                                  layer: TileStore(width: preset.width, height: preset.height), layerID: id)
        try doc.save()
        return doc
    }

    static func open(at url: URL) throws -> DrawingDocument {
        let (manifest, stores) = try DocumentPackage.read(from: url)
        guard let first = manifest.layers.first, let store = stores[first.id] else { throw PackageError.unreadableManifest }
        return DrawingDocument(url: url, manifest: manifest, layer: store, layerID: first.id)
    }

    // MARK: facts

    var title: String { manifest.title }
    var canvasWidth: Int { manifest.canvas.width }
    var canvasHeight: Int { manifest.canvas.height }
    var background: (UInt8, UInt8, UInt8, UInt8)? { manifest.canvas.backgroundPremultiplied }

    func settings() -> BrushSettings {
        BrushSettings(kind: tool == .paint ? .paint : .erase, size: brushSize, hardness: 0.85, spacing: 0.1,
                      opacity: 1, minScale: 0.2, smoothing: tool == .paint ? 0.2 : 0.1)
    }

    // MARK: drawing. Coordinates are canvas pixels.

    @discardableResult
    func beginStroke(x: Double, y: Double, pressure: Double) -> IntRect? {
        let e = StrokeEngine(layer: layer, settings: settings(), color: color)
        engine = e
        return e.begin(x: x, y: y, pressure: pressure)
    }

    @discardableResult
    func continueStroke(x: Double, y: Double, pressure: Double) -> IntRect? {
        engine?.append(x: x, y: y, pressure: pressure)
    }

    /// Returns true if a stroke was finished (so the caller should schedule an autosave).
    @discardableResult
    func endStroke() -> Bool {
        guard let e = engine else { return false }
        engine = nil
        dirty.formUnion(e.end(history: history))
        isEdited = true
        return true
    }

    /// Undo and redo return the pixel area that changed, for the renderer to refresh.
    func undo() -> IntRect? { apply(history.undo(on: layer)) }
    func redo() -> IntRect? { apply(history.redo(on: layer)) }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    private func apply(_ keys: [TileKey]?) -> IntRect? {
        guard let keys = keys else { return nil }
        dirty.formUnion(keys)
        isEdited = true
        return keys.reduce(IntRect(x0: 0, y0: 0, x1: 0, y1: 0)) { $0.union(layer.rect(of: $1)) }
    }

    // MARK: save, export

    /// Writes changed tiles, then commits the manifest. If it throws, nothing is marked saved.
    func save() throws {
        let updated = try DocumentPackage.write(manifest: manifest, layers: [layerID: layer],
                                                dirty: [layerID: dirty.isEmpty ? Set(layer.nonEmptyKeys) : dirty],
                                                to: url)
        manifest = updated
        dirty.removeAll()
        isEdited = false
    }

    func exportPNG(to destination: URL) throws {
        try PNGExporter.write(layer: layer, background: background, to: destination)
    }
}
