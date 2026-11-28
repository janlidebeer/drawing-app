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
    case selectRect
    case selectEllipse
    case move

    var label: String {
        switch self {
        case .paint: return "Paint"
        case .erase: return "Erase"
        case .smudge: return "Smudge"
        case .eyedropper: return "Eyedropper"
        case .fill: return "Fill"
        case .selectRect: return "Rectangle Select"
        case .selectEllipse: return "Ellipse Select"
        case .move: return "Move"
        }
    }

    /// Tools that draw a stroke by dragging. Eyedropper and Fill act on a click.
    var isStroke: Bool { self == .paint || self == .erase || self == .smudge }

    /// Tools that drag out a selection.
    var isSelection: Bool { self == .selectRect || self == .selectEllipse }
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

/// The parts of a layer that a person can change from the panel. Undo for layer changes swaps these.
struct LayerLook: Equatable {
    var name: String
    var visible: Bool
    var opacity: Double
    var blendMode: String
    var locked: Bool
    var alphaLock: Bool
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

    var look: LayerLook {
        get {
            LayerLook(name: info.name, visible: info.visible, opacity: info.opacity,
                      blendMode: info.blendMode, locked: info.locked, alphaLock: info.alphaLock)
        }
        set {
            info.name = newValue.name
            info.visible = newValue.visible
            info.opacity = newValue.opacity
            info.blendMode = newValue.blendMode
            info.locked = newValue.locked
            info.alphaLock = newValue.alphaLock
        }
    }

    var blend: BlendMode { BlendMode(name: info.blendMode) }
}

/// A selection being dragged out. Nothing is selected until it is finished, so cancelling leaves the
/// selection that was there before.
struct SelectionDrag: Equatable {
    var start: Vec2
    var current: Vec2
    var ellipse: Bool
    var mode: SelectionCombine
}

/// The layer list as it was at one moment: which layers, in what order, which is active, how each looks.
private struct StackState {
    var layers: [DocumentLayer]
    var active: Int
    var looks: [LayerLook]
}

/// One undoable step. A stroke, fill or clear is `pixels` (the layer keeps the tiles). Adding, deleting,
/// moving or changing a layer is `stack`. Merge Down is both, in one step.
private indirect enum UndoEntry {
    case pixels(DocumentLayer)
    case stack(before: StackState, after: StackState)
    case group([UndoEntry])
    /// Selected pixels were moved. Undo also puts the selection back where it was.
    case moved(DocumentLayer, before: CompactSelection?, after: CompactSelection?)

    var changesStack: Bool {
        switch self {
        case .pixels, .moved: return false
        case .stack: return true
        case .group(let items): return items.contains { $0.changesStack }
        }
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
    /// The selection was set, changed or cleared.
    var onSelectionChanged: (() -> Void)?

    /// The selected part of the canvas, or nil when nothing is selected (then everything can be painted).
    /// A selection is a view of the canvas, not an edit: it is not saved and not part of undo.
    private(set) var selection: SelectionMask?
    var hasSelection: Bool { selection != nil }
    /// Goes up every time the selection changes, so the outline is only rebuilt when it has to be.
    private(set) var selectionVersion = 0
    /// The selection being dragged out right now, shown as a preview outline.
    private(set) var selectionDrag: SelectionDrag?

    private var engine: StrokeDrawing?
    private var engineLayer: DocumentLayer?
    private var undoStack: [UndoEntry] = []
    private var redoStack: [UndoEntry] = []
    /// Lets a run of slider changes (layer opacity) count as one undo step.
    private var lastCoalesceKey: String?
    private var lastCoalesceTime = Date.distantPast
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
        layers.map { CompositeLayer(store: $0.store, opacity: $0.info.visible ? $0.info.opacity : 0, blend: $0.blend) }
    }

    func settings() -> BrushSettings {
        BrushSettings(kind: tool == .erase ? .erase : (tool == .smudge ? .smudge : .paint), size: brushSize, hardness: 0.85, spacing: 0.1,
                      opacity: brushOpacity, minScale: pressureSizing ? 0.2 : 1, smoothing: tool == .paint ? 0.2 : 0.1,
                      alphaLock: activeLayer.info.alphaLock)
    }

    /// False when the active layer is hidden (strokes would draw something the person cannot see) or locked.
    var canPaint: Bool { activeLayer.info.visible && !activeLayer.info.locked }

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
        e.mask = selection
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
        commit(.pixels(layer))
        if tool == .paint { RecentColors.shared.use(color) }
        return true
    }

    // MARK: selection

    private func setSelection(_ mask: SelectionMask?) {
        let next = (mask?.isEmpty ?? true) ? nil : mask
        if next == selection { return }
        selection = next
        selectionVersion += 1
        onSelectionChanged?()
    }

    func selectAll() {
        setSelection(SelectionMask.all(width: canvasWidth, height: canvasHeight))
    }

    func deselect() { setSelection(nil) }

    /// Swap selected and unselected. With no selection this selects everything.
    func invertSelection() {
        guard let s = selection else { selectAll(); return }
        setSelection(s.inverted())
    }

    /// Select a rectangle or an ellipse given by canvas pixels. `mode` joins it to the current selection.
    func select(rect: IntRect, ellipse: Bool, mode: SelectionCombine = .replace) {
        let w = canvasWidth, h = canvasHeight
        let shape = ellipse ? SelectionMask.ellipse(width: w, height: h, rect: rect)
                            : SelectionMask.rectangle(width: w, height: h, rect: rect)
        let base = selection ?? SelectionMask.none(width: w, height: h)
        setSelection(base.combined(with: shape, mode: mode))
    }

    // MARK: dragging out a selection. Points are canvas pixels.

    /// Start dragging a rectangle or ellipse (whichever the tool is). `mode` says how it joins the current selection.
    func beginSelectionDrag(at p: Vec2, mode: SelectionCombine = .replace) {
        guard tool.isSelection else { return }
        selectionDrag = SelectionDrag(start: p, current: p, ellipse: tool == .selectEllipse, mode: mode)
        onSelectionChanged?()
    }

    func updateSelectionDrag(to p: Vec2) {
        guard var drag = selectionDrag else { return }
        drag.current = p
        selectionDrag = drag
        onSelectionChanged?()
    }

    /// Finish the drag. A drag that barely moved is a click, which clears the selection (unless adding or
    /// subtracting). A drag entirely off the canvas changes nothing. Returns true if the selection changed.
    @discardableResult
    func endSelectionDrag(clickRadius: Double = 2) -> Bool {
        guard let drag = selectionDrag else { return false }
        selectionDrag = nil
        let version = selectionVersion
        let moved = max(abs(drag.current.x - drag.start.x), abs(drag.current.y - drag.start.y))
        if moved < clickRadius {
            if drag.mode == .replace { setSelection(nil) }
        } else {
            let raw = SelectionGeometry.rawRect(from: drag.start, to: drag.current)
            // Shapes clip themselves to the canvas. A drag entirely off the canvas changes nothing.
            if !raw.intersection(fullRect).isEmpty { select(rect: raw, ellipse: drag.ellipse, mode: drag.mode) }
        }
        onSelectionChanged?()
        return selectionVersion != version
    }

    /// Abandon the drag; the selection stays as it was.
    func cancelSelectionDrag() {
        guard selectionDrag != nil else { return }
        selectionDrag = nil
        onSelectionChanged?()
    }

    // MARK: copy, cut, paste

    /// True when the active layer holds anything that could be copied.
    var canCopy: Bool { !activeLayer.store.tiles.isEmpty }

    /// The selected pixels of the active layer (its whole content if nothing is selected). Nil if there are none.
    func copySelection() -> ClipImage? {
        SelectionClip.copy(from: activeLayer.store, mask: selection)
    }

    /// Copy, then clear what was copied, as one undo step. Nil if the layer is locked or hidden, or holds nothing.
    @discardableResult
    func cutSelection() -> ClipImage? {
        guard canPaint, let clip = copySelection() else { return nil }
        if let sel = selection, sel.width == canvasWidth, sel.height == canvasHeight {
            _ = clearSelected(sel, in: activeLayer)
        } else {
            _ = clearActiveLayer()
        }
        return clip
    }

    /// Paste as a new layer above the active one, in one undo step. In place puts it where it was copied from;
    /// otherwise it is centred. The pasted area becomes the selection and the Move tool is chosen, so it can be
    /// dragged straight away. False if the layer limit is reached or nothing would land on the canvas.
    @discardableResult
    func paste(_ clip: ClipImage, inPlace: Bool) -> Bool {
        guard canAddLayer else { return false }
        let w = canvasWidth, h = canvasHeight
        let ox = inPlace ? clip.x : (w - clip.width) / 2
        let oy = inPlace ? clip.y : (h - clip.height) / 2
        let store = TileStore(width: w, height: h)
        let placed = SelectionClip.place(clip, into: store, atX: ox, atY: oy)
        if placed.isEmpty { return false }
        var n = layers.count + 1
        while layers.contains(where: { $0.info.name == "Pasted \(n)" }) { n += 1 }
        let info = Manifest.LayerInfo(id: UUID().uuidString.lowercased(), name: "Pasted \(n)")
        let layer = DocumentLayer(info: info, store: store)
        layer.dirty = Set(store.tiles.keys)
        insertAboveActive(layer)
        setSelection(SelectionMask.rectangle(width: w, height: h, rect: placed))
        tool = .move
        return true
    }

    // MARK: moving the selected pixels. Offsets are whole canvas pixels from where the drag started.

    private var move: FloatingMove?
    private var moveLayer: DocumentLayer?
    private var moveSelectionBefore: SelectionMask?

    var isMoving: Bool { move != nil }

    /// How far the lifted pixels are from where they started; nil when not moving. The outline is drawn this far off.
    var moveOffset: (dx: Int, dy: Int)? { move?.offset }

    /// Lift the selected pixels of the active layer (the whole layer if nothing is selected).
    /// False when the layer is hidden or locked, or holds nothing in the selection.
    @discardableResult
    func beginMove() -> Bool {
        guard canPaint, move == nil else { return false }
        let layer = activeLayer
        guard let m = FloatingMove(layer: layer.store, mask: selection) else { return false }
        move = m
        moveLayer = layer
        moveSelectionBefore = selection
        return true
    }

    /// Returns the canvas area that changed, to redraw.
    @discardableResult
    func updateMove(dx: Int, dy: Int) -> IntRect? { move?.move(dx: dx, dy: dy) }

    /// Finish the move as one undo step. The selection goes with the pixels. False if nothing changed.
    @discardableResult
    func endMove() -> Bool {
        guard let m = move, let layer = moveLayer else { return false }
        let off = m.offset
        let before = moveSelectionBefore
        move = nil
        moveLayer = nil
        moveSelectionBefore = nil
        let touched = m.end(history: layer.history)
        if touched.isEmpty {
            onSelectionChanged?()
            return false
        }
        layer.dirty.formUnion(touched)
        let after = before?.translated(dx: off.dx, dy: off.dy)
        setSelection(after)
        commit(.moved(layer, before: before.map { CompactSelection($0) }, after: after.map { CompactSelection($0) }))
        onSelectionChanged?()
        return true
    }

    /// Abandon the move; the layer and the selection stay as they were. Returns the area to redraw.
    @discardableResult
    func cancelMove() -> IntRect? {
        guard let m = move else { return nil }
        move = nil
        moveLayer = nil
        moveSelectionBefore = nil
        let area = m.cancel()
        onSelectionChanged?()
        return area
    }

    // MARK: fill, eyedropper, swap colours

    /// Fills the area around a canvas pixel on the active layer. Returns the changed area, or nil if nothing changed.
    @discardableResult
    func fill(x: Int, y: Int) -> IntRect? {
        guard canPaint else { return nil }
        let layer = activeLayer
        guard let result = FloodFill.fill(layer: layer.store, x: x, y: y, color: (color.r, color.g, color.b),
                                          tolerance: Int((fillThreshold * 255).rounded()),
                                          alphaLock: layer.info.alphaLock,
                                          mask: selection) else { return nil }
        layer.history.record(before: result.before)
        layer.dirty.formUnion(result.before.keys)
        commit(.pixels(layer))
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

    // MARK: undo and redo. One list of steps, strokes and layer changes together.

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Both return the pixel area that changed, for the renderer.
    func undo() -> IntRect? { step(undoing: true) }
    func redo() -> IntRect? { step(undoing: false) }

    private func commit(_ entry: UndoEntry) {
        undoStack.append(entry)
        if undoStack.count > Self.maxUndoSteps { undoStack.removeFirst(undoStack.count - Self.maxUndoSteps) }
        redoStack.removeAll()
        lastCoalesceKey = nil
        markEdited()
    }

    private func step(undoing: Bool) -> IntRect? {
        lastCoalesceKey = nil
        while let entry = undoing ? undoStack.popLast() : redoStack.popLast() {
            guard let rect = apply(entry, undoing: undoing) else { continue }
            if undoing { redoStack.append(entry) } else { undoStack.append(entry) }
            markEdited()
            if entry.changesStack { onLayersChanged?() }
            return rect
        }
        return nil
    }

    private func apply(_ entry: UndoEntry, undoing: Bool) -> IntRect? {
        let none = IntRect(x0: 0, y0: 0, x1: 0, y1: 0)
        switch entry {
        case .pixels(let layer):
            guard let keys = undoing ? layer.history.undo(on: layer.store) : layer.history.redo(on: layer.store) else { return nil }
            layer.dirty.formUnion(keys)
            return keys.reduce(none) { $0.union(layer.store.rect(of: $1)) }
        case .moved(let layer, let before, let after):
            guard let keys = undoing ? layer.history.undo(on: layer.store) : layer.history.redo(on: layer.store) else { return nil }
            layer.dirty.formUnion(keys)
            if before != nil || after != nil { setSelection((undoing ? before : after)?.expanded()) }
            return keys.reduce(none) { $0.union(layer.store.rect(of: $1)) }
        case .stack(let before, let after):
            restore(undoing ? before : after)
            return fullRect
        case .group(let items):
            var rect = none
            for item in (undoing ? Array(items.reversed()) : items) {
                guard let r = apply(item, undoing: undoing) else { return nil }
                rect = rect.union(r)
            }
            return rect
        }
    }

    private func captureStack() -> StackState {
        StackState(layers: layers, active: activeIndex, looks: layers.map { $0.look })
    }

    private func restore(_ s: StackState) {
        let present = Set(layers.map { ObjectIdentifier($0) })
        for l in s.layers where !present.contains(ObjectIdentifier(l)) {
            // Coming back after being removed. A save in between may have deleted its files, so write it all again.
            l.info.tiles = [:]
            l.dirty = Set(l.store.tiles.keys)
        }
        layers = s.layers
        for (l, look) in zip(s.layers, s.looks) { l.look = look }
        activeIndex = min(max(s.active, 0), layers.count - 1)
    }

    /// Runs a change to the layer list as one undo step. With a `coalesce` key, quick repeats of the same
    /// change (dragging the opacity slider) are folded into the step before.
    private func changeStack(coalesce key: String? = nil, _ body: () -> Void) {
        let now = Date()
        let before = captureStack()
        body()
        let after = captureStack()
        if let key = key, key == lastCoalesceKey, now.timeIntervalSince(lastCoalesceTime) < 1.0,
           case .stack(let first, _)? = undoStack.last {
            undoStack[undoStack.count - 1] = .stack(before: first, after: after)
            markEdited()
        } else {
            commit(.stack(before: before, after: after))
        }
        lastCoalesceKey = key
        lastCoalesceTime = now
        onLayersChanged?()
    }

    // MARK: layers

    func selectLayer(_ index: Int) {
        guard index >= 0, index < layers.count, index != activeIndex else { return }
        activeIndex = index
        onLayersChanged?()
    }

    /// The most layers this canvas size allows, so that a full stack still fits in memory (about 1.5 GB).
    var maxLayers: Int {
        let perLayer = max(1, canvasWidth * canvasHeight * 4)
        return max(4, min(100, 1_500_000_000 / perLayer))
    }

    var canAddLayer: Bool { layers.count < maxLayers }

    private func insertAboveActive(_ layer: DocumentLayer) {
        changeStack {
            layers.insert(layer, at: activeIndex + 1)
            activeIndex += 1
        }
    }

    /// A new empty layer above the active one.
    func addLayer() {
        guard canAddLayer else { return }
        var n = layers.count + 1
        while layers.contains(where: { $0.info.name == "Layer \(n)" }) { n += 1 }
        let info = Manifest.LayerInfo(id: UUID().uuidString.lowercased(), name: "Layer \(n)")
        insertAboveActive(DocumentLayer(info: info, store: TileStore(width: canvasWidth, height: canvasHeight)))
    }

    /// A copy of the active layer, with its pixels, above it.
    func duplicateActiveLayer() {
        guard canAddLayer else { return }
        let source = activeLayer
        let store = TileStore(width: canvasWidth, height: canvasHeight)
        for (key, tile) in source.store.tiles { store.setTile(key, tile) }
        let info = Manifest.LayerInfo(id: UUID().uuidString.lowercased(), name: source.info.name + " copy",
                                      visible: source.info.visible, opacity: source.info.opacity,
                                      blendMode: source.info.blendMode, alphaLock: source.info.alphaLock)
        let copy = DocumentLayer(info: info, store: store)
        copy.dirty = Set(store.tiles.keys)
        insertAboveActive(copy)
    }

    var canDeleteLayer: Bool { layers.count > 1 }

    func deleteActiveLayer() {
        guard canDeleteLayer else { return }
        changeStack {
            layers.remove(at: activeIndex)
            activeIndex = min(activeIndex, layers.count - 1)
        }
    }

    var canMoveActiveLayerUp: Bool { activeIndex < layers.count - 1 }
    var canMoveActiveLayerDown: Bool { activeIndex > 0 }

    func moveActiveLayer(up: Bool) {
        let to = activeIndex + (up ? 1 : -1)
        guard to >= 0, to < layers.count else { return }
        changeStack {
            layers.swapAt(activeIndex, to)
            activeIndex = to
        }
    }

    /// Empties the active layer. False if it is locked, hidden or already empty.
    @discardableResult
    func clearActiveLayer() -> Bool {
        guard canPaint else { return false }
        let layer = activeLayer
        if let sel = selection, sel.width == canvasWidth, sel.height == canvasHeight {
            return clearSelected(sel, in: layer)
        }
        let before = layer.store.snapshot()
        if before.isEmpty { return false }
        for key in before.keys { layer.store.setTile(key, nil) }
        layer.history.record(before: before)
        layer.dirty.formUnion(before.keys)
        commit(.pixels(layer))
        onLayersChanged?()
        return true
    }

    /// Clears only the selected pixels of a layer (partly selected pixels fade by that fraction).
    private func clearSelected(_ sel: SelectionMask, in layer: DocumentLayer) -> Bool {
        let ts = TileStore.tileSize
        var before: [TileKey: [UInt8]] = [:]
        for key in layer.store.tileKeys(covering: sel.bounds) {
            guard let tile = layer.store.tile(at: key) else { continue }
            let r = layer.store.rect(of: key)
            var out = tile
            var changed = false
            for y in r.y0..<r.y1 {
                for x in r.x0..<r.x1 {
                    let m = Int(sel.data[y * sel.width + x])
                    if m == 0 { continue }
                    let o = ((y % ts) * ts + (x % ts)) * 4
                    for ch in 0..<4 {
                        let v = (Int(out[o + ch]) * (255 - m) + 127) / 255
                        if v != Int(out[o + ch]) {
                            out[o + ch] = UInt8(v)
                            changed = true
                        }
                    }
                }
            }
            if changed {
                before[key] = tile
                layer.store.setTile(key, out)
                layer.store.removeTileIfEmpty(key)
            }
        }
        if before.isEmpty { return false }
        layer.history.record(before: before)
        layer.dirty.formUnion(before.keys)
        commit(.pixels(layer))
        onLayersChanged?()
        return true
    }

    /// Needs a layer below that is not locked.
    var canMergeDown: Bool { activeIndex > 0 && !layers[activeIndex - 1].info.locked }

    /// Mixes the active layer into the one below it, using its opacity and blend mode, and removes it.
    func mergeActiveLayerDown() {
        guard canMergeDown else { return }
        let upper = activeLayer
        let lower = layers[activeIndex - 1]
        let touched = Compositing.merge(top: upper.store, opacity: upper.info.visible ? upper.info.opacity : 0,
                                        blend: upper.blend, into: lower.store)
        var items: [UndoEntry] = []
        if !touched.isEmpty {
            lower.history.record(before: touched)
            lower.dirty.formUnion(touched.keys)
            items.append(.pixels(lower))
        }
        let before = captureStack()
        layers.remove(at: activeIndex)
        activeIndex -= 1
        items.append(.stack(before: before, after: captureStack()))
        commit(.group(items))
        onLayersChanged?()
    }

    private func editLook(_ index: Int, coalesce key: String? = nil, _ change: (inout LayerLook) -> Void) {
        guard index >= 0, index < layers.count else { return }
        var look = layers[index].look
        change(&look)
        if look == layers[index].look { return }
        changeStack(coalesce: key) { layers[index].look = look }
    }

    func renameLayer(_ index: Int, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return }
        editLook(index) { $0.name = clean }
    }

    func setLayerVisible(_ index: Int, _ visible: Bool) { editLook(index) { $0.visible = visible } }

    func setLayerOpacity(_ index: Int, _ opacity: Double) {
        guard index >= 0, index < layers.count else { return }
        editLook(index, coalesce: "opacity-\(layers[index].info.id)") { $0.opacity = min(max(opacity, 0), 1) }
    }

    func setLayerBlend(_ index: Int, _ mode: BlendMode) { editLook(index) { $0.blendMode = mode.rawValue } }
    func setLayerLocked(_ index: Int, _ locked: Bool) { editLook(index) { $0.locked = locked } }
    func setLayerAlphaLock(_ index: Int, _ on: Bool) { editLook(index) { $0.alphaLock = on } }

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
