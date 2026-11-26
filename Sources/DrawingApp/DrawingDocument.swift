import Foundation
import CanvasKit
import BrushKit
import DocumentKit

enum Tool {
    case paint
    case erase
    case smudge
    case eyedropper
    case fill

    var label: String {
        switch self {
        case .paint: return "Paint"
        case .erase: return "Erase"
        case .smudge: return "Smudge"
        case .eyedropper: return "Eyedropper"
        case .fill: return "Fill"
        }
    }

    /// Tools that draw a stroke by dragging. Eyedropper and Fill act on a click.
    var isStroke: Bool { self == .paint || self == .erase || self == .smudge }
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

/// One layer while its artwork is open: what the manifest says about it, its pixels, its own undo
/// history, and the tiles changed since the last save.
final class DocumentLayer {
    var info: Manifest.LayerInfo
    let store: TileStore
    let history = UndoHistory(limit: 250)
    var dirty = Set<TileKey>()

    init(info: Manifest.LayerInfo, store: TileStore) {
        self.info = info
        self.store = store
    }
}

/// One open artwork: its layers, the brush and colour in use, undo across layers, and saving.
final class DrawingDocument {
    static let maxUndoSteps = 250

    let url: URL
    private(set) var manifest: Manifest
    /// Bottom layer first.
    private(set) var layers: [DocumentLayer]
    private(set) var activeIndex: Int

    var tool: Tool = .paint { didSet { onBrushChanged?() } }
    /// Diameter in canvas pixels, 1...500.
    var brushSize: Double = 14 { didSet { onBrushChanged?() } }
    /// 0.01...1
    var brushOpacity: Double = 1 { didSet { onBrushChanged?() } }
    var color = PaintColor(r: 28, g: 28, b: 28) { didSet { onBrushChanged?() } }
    /// How different a pixel may be from the one clicked and still be filled, 0...1 of the full range.
    var fillThreshold: Double = 0.15

    /// Off: every mark is exactly `brushSize` wide. On: pressure (or pointer speed with a mouse) changes the width.
    var pressureSizing = false { didSet { onBrushChanged?() } }

    /// The brush, tool or colour changed (from a menu key or from the panel).
    var onBrushChanged: (() -> Void)?
    /// A layer was added, removed, moved, renamed or changed, or the active layer changed.
    var onLayersChanged: (() -> Void)?

    private var engine: StrokeDrawing?
    private var engineLayer: DocumentLayer?
    /// Ids of the layers that got each undoable stroke, oldest first. Lets undo walk across layers.
    private var undoOrder: [String] = []
    private var redoOrder: [String] = []
    private(set) var isEdited = false
    private var thumbnailStale = true

    private init(url: URL, manifest: Manifest, layers: [DocumentLayer]) {
        self.url = url
        self.manifest = manifest
        self.layers = layers
        self.activeIndex = layers.count - 1
    }

    // MARK: create, open

    /// A new, empty artwork written to disk straight away, so it exists in the Gallery and autosave can follow.
    static func create(title: String, preset: CanvasPreset, at url: URL) throws -> DrawingDocument {
        let manifest = Manifest.new(title: title, width: preset.width, height: preset.height,
                                    dpi: preset.dpi, backgroundHex: "#FFFFFF")
        let layers = manifest.layers.map {
            DocumentLayer(info: $0, store: TileStore(width: preset.width, height: preset.height))
        }
        let doc = DrawingDocument(url: url, manifest: manifest, layers: layers)
        try doc.save()
        doc.writeThumbnailIfStale()
        return doc
    }

    static func open(at url: URL) throws -> DrawingDocument {
        let (manifest, stores) = try DocumentPackage.read(from: url)
        var layers: [DocumentLayer] = []
        for info in manifest.layers {
            guard let store = stores[info.id] else { throw PackageError.unreadableManifest }
            layers.append(DocumentLayer(info: info, store: store))
        }
        if layers.isEmpty { throw PackageError.unreadableManifest }
        return DrawingDocument(url: url, manifest: manifest, layers: layers)
    }

    // MARK: facts

    var title: String { manifest.title }
    var canvasWidth: Int { manifest.canvas.width }
    var canvasHeight: Int { manifest.canvas.height }
    var background: (UInt8, UInt8, UInt8, UInt8)? { manifest.canvas.backgroundPremultiplied }
    var fullRect: IntRect { IntRect(x0: 0, y0: 0, x1: canvasWidth, y1: canvasHeight) }

    var activeLayer: DocumentLayer { layers[activeIndex] }

    /// Every layer for the compositor. A hidden layer is passed with opacity 0, which the compositor skips,
    /// so the list is never empty and always carries the canvas size.
    var compositeLayers: [CompositeLayer] {
        layers.map { CompositeLayer(store: $0.store, opacity: $0.info.visible ? $0.info.opacity : 0) }
    }

    func settings() -> BrushSettings {
        BrushSettings(kind: tool == .erase ? .erase : (tool == .smudge ? .smudge : .paint), size: brushSize, hardness: 0.85, spacing: 0.1,
                      opacity: brushOpacity, minScale: pressureSizing ? 0.2 : 1, smoothing: tool == .paint ? 0.2 : 0.1)
    }

    /// False when the active layer is hidden: strokes would draw something the person cannot see.
    var canPaint: Bool { activeLayer.info.visible }

    // MARK: drawing. Coordinates are canvas pixels.

    @discardableResult
    func beginStroke(x: Double, y: Double, pressure: Double) -> IntRect? {
        guard canPaint else { return nil }
        let layer = activeLayer
        guard tool.isStroke else { return nil }
        let e: StrokeDrawing
        if tool == .smudge {
            e = SmudgeEngine(layer: layer.store, settings: settings())
        } else {
            e = StrokeEngine(layer: layer.store, settings: settings(), color: color)
        }
        engine = e
        engineLayer = layer
        return e.begin(x: x, y: y, pressure: pressure)
    }

    @discardableResult
    func continueStroke(x: Double, y: Double, pressure: Double) -> IntRect? {
        engine?.append(x: x, y: y, pressure: pressure)
    }

    /// Returns true if a stroke was finished (so the caller should schedule an autosave).
    @discardableResult
    func endStroke() -> Bool {
        guard let e = engine, let layer = engineLayer else { return false }
        engine = nil
        engineLayer = nil
        let touched = e.end(history: layer.history)
        if touched.isEmpty { return false }
        layer.dirty.formUnion(touched)
        undoOrder.append(layer.info.id)
        if undoOrder.count > Self.maxUndoSteps { undoOrder.removeFirst(undoOrder.count - Self.maxUndoSteps) }
        redoOrder.removeAll()
        markEdited()
        if tool == .paint { RecentColors.shared.use(color) }
        return true
    }

    // MARK: fill, eyedropper, swap colours

    /// Fills the area around a canvas pixel on the active layer. Returns the changed area, or nil if nothing changed.
    @discardableResult
    func fill(x: Int, y: Int) -> IntRect? {
        guard canPaint else { return nil }
        let layer = activeLayer
        guard let result = FloodFill.fill(layer: layer.store, x: x, y: y, color: (color.r, color.g, color.b),
                                          tolerance: Int((fillThreshold * 255).rounded())) else { return nil }
        layer.history.record(before: result.before)
        layer.dirty.formUnion(result.before.keys)
        undoOrder.append(layer.info.id)
        if undoOrder.count > Self.maxUndoSteps { undoOrder.removeFirst(undoOrder.count - Self.maxUndoSteps) }
        redoOrder.removeAll()
        markEdited()
        RecentColors.shared.use(color)
        return result.rect
    }

    /// The colour you see at a canvas pixel, all visible layers and the background together.
    func sampleColor(x: Int, y: Int) -> PaintColor? {
        guard x >= 0, y >= 0, x < canvasWidth, y < canvasHeight else { return nil }
        let px = Compositing.flatten(layers: compositeLayers, background: background,
                                     rect: IntRect(x0: x, y0: y, x1: x + 1, y1: y + 1))
        guard px.count == 4, px[3] > 0 else { return nil }
        let a = Int(px[3])
        func straight(_ v: UInt8) -> UInt8 { UInt8(min(255, (Int(v) * 255 + a / 2) / a)) }
        return PaintColor(r: straight(px[0]), g: straight(px[1]), b: straight(px[2]))
    }

    /// Makes the colour at a canvas pixel the current colour. False if the pixel is outside or see-through.
    @discardableResult
    func pickColor(x: Int, y: Int) -> Bool {
        guard let c = sampleColor(x: x, y: y) else { return false }
        if c != color { color = c }
        return true
    }

    /// Swaps the current colour with the last different colour used (key X). Pressing it again swaps back.
    func swapColors() {
        guard let other = RecentColors.shared.colors.first(where: { $0 != color }) else { return }
        let current = color
        color = other
        RecentColors.shared.use(current)
    }

    // MARK: undo and redo, across layers. They return the pixel area that changed, for the renderer.

    var canUndo: Bool { !undoOrder.isEmpty }
    var canRedo: Bool { !redoOrder.isEmpty }

    func undo() -> IntRect? { step(from: &undoOrder, to: &redoOrder) { $0.history.undo(on: $0.store) } }
    func redo() -> IntRect? { step(from: &redoOrder, to: &undoOrder) { $0.history.redo(on: $0.store) } }

    private func step(from source: inout [String], to target: inout [String],
                      _ action: (DocumentLayer) -> [TileKey]?) -> IntRect? {
        while let id = source.popLast() {
            guard let layer = layers.first(where: { $0.info.id == id }),
                  let keys = action(layer) else { continue }
            target.append(id)
            layer.dirty.formUnion(keys)
            markEdited()
            return keys.reduce(IntRect(x0: 0, y0: 0, x1: 0, y1: 0)) { $0.union(layer.store.rect(of: $1)) }
        }
        return nil
    }

    // MARK: layers. Changing these is not undoable yet (milestone 2b).

    func selectLayer(_ index: Int) {
        guard index >= 0, index < layers.count, index != activeIndex else { return }
        activeIndex = index
        onLayersChanged?()
    }

    /// A new empty layer above the active one.
    func addLayer() {
        var n = layers.count + 1
        while layers.contains(where: { $0.info.name == "Layer \(n)" }) { n += 1 }
        let info = Manifest.LayerInfo(id: UUID().uuidString.lowercased(), name: "Layer \(n)")
        let layer = DocumentLayer(info: info, store: TileStore(width: canvasWidth, height: canvasHeight))
        layers.insert(layer, at: activeIndex + 1)
        activeIndex += 1
        markEdited()
        onLayersChanged?()
    }

    var canDeleteLayer: Bool { layers.count > 1 }

    func deleteActiveLayer() {
        guard canDeleteLayer else { return }
        let id = layers[activeIndex].info.id
        layers.remove(at: activeIndex)
        undoOrder.removeAll { $0 == id }
        redoOrder.removeAll { $0 == id }
        activeIndex = min(activeIndex, layers.count - 1)
        markEdited()
        onLayersChanged?()
    }

    var canMoveActiveLayerUp: Bool { activeIndex < layers.count - 1 }
    var canMoveActiveLayerDown: Bool { activeIndex > 0 }

    func moveActiveLayer(up: Bool) {
        let to = activeIndex + (up ? 1 : -1)
        guard to >= 0, to < layers.count else { return }
        layers.swapAt(activeIndex, to)
        activeIndex = to
        markEdited()
        onLayersChanged?()
    }

    func renameLayer(_ index: Int, to name: String) {
        guard index >= 0, index < layers.count else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean == layers[index].info.name { return }
        layers[index].info.name = clean
        markEdited()
        onLayersChanged?()
    }

    func setLayerVisible(_ index: Int, _ visible: Bool) {
        guard index >= 0, index < layers.count, layers[index].info.visible != visible else { return }
        layers[index].info.visible = visible
        markEdited()
        onLayersChanged?()
    }

    func setLayerOpacity(_ index: Int, _ opacity: Double) {
        guard index >= 0, index < layers.count else { return }
        layers[index].info.opacity = min(max(opacity, 0), 1)
        markEdited()
        onLayersChanged?()
    }

    private func markEdited() {
        isEdited = true
        thumbnailStale = true
    }

    // MARK: save, export

    /// Writes changed tiles and the layer list, then commits the manifest. If it throws, nothing is marked saved.
    func save() throws {
        var next = manifest
        next.layers = layers.map { $0.info }
        var stores: [String: TileStore] = [:]
        var dirty: [String: Set<TileKey>] = [:]
        for l in layers {
            stores[l.info.id] = l.store
            dirty[l.info.id] = l.dirty
        }
        let updated = try DocumentPackage.write(manifest: next, layers: stores, dirty: dirty, to: url)
        manifest = updated
        for l in layers {
            if let info = updated.layers.first(where: { $0.id == l.info.id }) { l.info = info }
            l.dirty.removeAll()
        }
        isEdited = false
    }

    /// The Gallery picture. Cheap, but not done on every autosave: on explicit save, close and quit.
    func writeThumbnailIfStale() {
        guard thumbnailStale else { return }
        do {
            try DocumentPackage.writeThumbnail(layers: compositeLayers, background: background, to: url)
            thumbnailStale = false
        } catch {
            // A missing thumbnail is not worth an alert. The Gallery shows a placeholder.
        }
    }

    func exportPNG(to destination: URL) throws {
        try PNGExporter.write(layers: compositeLayers, background: background, to: destination)
    }
}

/// The last colours painted with, newest first, kept between runs.
final class RecentColors {
    static let shared = RecentColors()
    static let limit = 8
    private let key = "recentColors.v1"
    private(set) var colors: [PaintColor] = []
    var onChange: (() -> Void)?

    private init() {
        let hexes = UserDefaults.standard.stringArray(forKey: key) ?? []
        colors = hexes.compactMap { PaintColor(hex: $0) }
    }

    func use(_ color: PaintColor) {
        if colors.first == color { return }
        colors.removeAll { $0 == color }
        colors.insert(color, at: 0)
        if colors.count > Self.limit { colors.removeLast(colors.count - Self.limit) }
        UserDefaults.standard.set(colors.map { $0.hex }, forKey: key)
        onChange?()
    }
}

extension PaintColor {
    /// "#RRGGBB" in the working colour space (Display P3).
    var hex: String { String(format: "#%02X%02X%02X", r, g, b) }

    /// Accepts "#RRGGBB" or "RRGGBB".
    init?(hex text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(r: UInt8((v >> 16) & 0xFF), g: UInt8((v >> 8) & 0xFF), b: UInt8(v & 0xFF))
    }
}
