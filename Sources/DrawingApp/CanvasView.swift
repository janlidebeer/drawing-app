import AppKit
import MetalKit
import CanvasKit
import BrushKit
import InputKit

/// The drawing surface (S04). Takes pen, mouse and trackpad input, turns it into strokes on the document,
/// and owns the viewport (zoom, pan, rotate). Flipped, so view points and canvas pixels both have y pointing down.
final class CanvasView: MTKView {
    private let document: DrawingDocument
    private var renderer: MetalCanvasRenderer!
    private var viewport: Viewport
    private var pressureSimulator = PressureSimulator()
    /// Pressure of the stroke being drawn, so the ring can shrink with the mark. Nil when not drawing.
    private var ringPressure: Double?
    private var strokeActive = false
    /// True while the eyedropper is held down and following the pointer.
    private var sampling = false
    /// True while a selection is being dragged out.
    private var selecting = false
    /// True while selected pixels are being dragged, and the canvas point where the drag started.
    private var moving = false
    private var moveAnchor = Vec2(0, 0)
    private var outlineVersion = -1
    private var outlineSegments: [OutlineSegment] = []
    private var hasFitted = false
    private let brushCursor = BrushCursorView()
    private let outline = SelectionOutlineView()
    private var lastPointer: Vec2?

    /// Called after something that should be saved changes (a stroke, undo, redo).
    var onEdited: (() -> Void)?
    /// Text for the status bar.
    var onStatus: ((String) -> Void)?

    init(frame: NSRect, document: DrawingDocument) {
        self.document = document
        self.viewport = Viewport(viewSize: Vec2(Double(max(frame.width, 1)), Double(max(frame.height, 1))))
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("This Mac has no Metal GPU, which the canvas needs.")
        }
        super.init(frame: frame, device: device)
        colorPixelFormat = .bgra8Unorm
        colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        framebufferOnly = true
        isPaused = true
        enableSetNeedsDisplay = true
        applyTheme()
        guard let r = MetalCanvasRenderer(view: self, document: document, viewport: viewport) else {
            fatalError("The canvas renderer could not start (Metal pipeline failed to build).")
        }
        renderer = r
        delegate = r
        addSubview(outline)
        addSubview(brushCursor)
    }

    required init(coder: NSCoder) {
        fatalError("CanvasView is created in code")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: layout, appearance

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        viewport.resize(to: Vec2(Double(max(newSize.width, 1)), Double(max(newSize.height, 1))))
        if !hasFitted && newSize.width > 100 && newSize.height > 100 {
            hasFitted = true
            viewport.fit(canvasWidth: Double(document.canvasWidth), canvasHeight: Double(document.canvasHeight))
        }
        redraw()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
        redraw()
    }

    private func applyTheme() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let c = Tokens.NS.bg.usingColorSpace(.deviceRGB) ?? NSColor.black
            self.clearColor = MTLClearColor(red: Double(c.redComponent), green: Double(c.greenComponent),
                                            blue: Double(c.blueComponent), alpha: 1)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    private func redraw() {
        renderer?.viewport = viewport
        draw()
        updateBrushCursor()
        updateOutline()
    }

    /// The ring that shows the brush size under the pointer. It sits on top of the canvas and never takes clicks.
    private func updateBrushCursor() {
        guard let p = lastPointer, document.tool.isStroke else { brushCursor.isHidden = true; return }
        brushCursor.isHidden = false
        brushCursor.frame = bounds
        brushCursor.update(centre: CGPoint(x: p.x, y: p.y),
                           diameter: CGFloat(ringDiameter() * viewport.zoom),
                           erasing: document.tool == .erase)
    }

    /// The selection's outline, and the shape being dragged. The outline is rebuilt only when the selection changes.
    private func updateOutline() {
        if outlineVersion != document.selectionVersion {
            outlineVersion = document.selectionVersion
            outlineSegments = document.selection?.outline() ?? []
        }
        outline.frame = bounds
        var preview: (a: Vec2, b: Vec2, ellipse: Bool)?
        if let d = document.selectionDrag { preview = (d.start, d.current, d.ellipse) }
        let shift = document.moveOffset.map { Vec2(Double($0.dx), Double($0.dy)) } ?? Vec2(0, 0)
        outline.update(viewport: viewport, segments: outlineSegments, preview: preview, offset: shift)
    }

    /// Called when the selection was set, changed, cleared or is being dragged out.
    func selectionDidChange() { updateOutline() }

    /// Canvas-pixel width of the mark the brush would leave right now.
    private func ringDiameter() -> Double {
        guard document.pressureSizing, let pr = ringPressure else { return document.brushSize }
        return document.settings().radius(pressure: pr) * 2
    }

    override func mouseExited(with event: NSEvent) {
        lastPointer = nil
        updateBrushCursor()
    }

    // MARK: pen, mouse, trackpad

    private func point(of event: NSEvent) -> Vec2 {
        let p = convert(event.locationInWindow, from: nil)
        return Vec2(Double(p.x), Double(p.y))
    }

    private func pressure(of event: NSEvent, at p: Vec2) -> Double {
        if event.subtype == .tabletPoint { return Double(event.pressure) }
        return pressureSimulator.pressure(x: p.x, y: p.y, time: event.timestamp)
    }

    /// Holding Option turns any tool into the eyedropper for one click (the "modify" key, recon src 3 5).
    private func effectiveTool(for event: NSEvent) -> Tool {
        if document.tool.isSelection || document.tool == .move { return document.tool }   // there Option means subtract
        return event.modifierFlags.contains(.option) ? .eyedropper : document.tool
    }

    private func pickColor(at c: Vec2) {
        document.pickColor(x: Int(c.x.rounded(.down)), y: Int(c.y.rounded(.down)))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressureSimulator.reset()
        let p = point(of: event)
        let c = viewport.viewToCanvas(p)
        switch effectiveTool(for: event) {
        case .eyedropper:
            sampling = true
            pickColor(at: c)
            reportPointer(p, pressure: nil)
            return
        case .fill:
            if let dirty = document.fill(x: Int(c.x.rounded(.down)), y: Int(c.y.rounded(.down))) {
                renderer.upload(dirty)
                redraw()
                onEdited?()
            } else if !document.canPaint {
                NSSound.beep()
            }
            reportPointer(p, pressure: nil)
            return
        case .move:
            guard document.canPaint else {
                NSSound.beep()   // the layer is hidden or locked
                return
            }
            guard document.beginMove() else {
                NSSound.beep()   // nothing selected has any colour
                return
            }
            moving = true
            moveAnchor = c
            reportMove(dx: 0, dy: 0)
            return
        case .selectRect, .selectEllipse:
            // Shift adds to the selection, Option takes away from it, no key replaces it.
            let mode: SelectionCombine = event.modifierFlags.contains(.option) ? .subtract
                : (event.modifierFlags.contains(.shift) ? .add : .replace)
            selecting = true
            document.beginSelectionDrag(at: c, mode: mode)
            reportSelectionDrag()
            return
        default:
            break
        }
        guard document.canPaint else {
            NSSound.beep()   // the layer is hidden or locked
            return
        }
        strokeActive = true
        let p0 = pressure(of: event, at: p)
        ringPressure = p0
        if let dirty = document.beginStroke(x: c.x, y: c.y, pressure: p0) {
            renderer.upload(dirty)
        }
        redraw()
        reportPointer(p, pressure: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        if moving {
            let c = viewport.viewToCanvas(point(of: event))
            let dx = Int((c.x - moveAnchor.x).rounded()), dy = Int((c.y - moveAnchor.y).rounded())
            if let dirty = document.updateMove(dx: dx, dy: dy) { renderer.upload(dirty) }
            redraw()
            reportMove(dx: dx, dy: dy)
            return
        }
        if selecting {
            document.updateSelectionDrag(to: viewport.viewToCanvas(point(of: event)))
            reportSelectionDrag()
            return
        }
        if sampling {
            let p = point(of: event)
            pickColor(at: viewport.viewToCanvas(p))
            reportPointer(p, pressure: nil)
            return
        }
        guard strokeActive else { return }
        let p = point(of: event)
        let c = viewport.viewToCanvas(p)
        let pr = pressure(of: event, at: p)
        ringPressure = pr
        if let dirty = document.continueStroke(x: c.x, y: c.y, pressure: pr) {
            renderer.upload(dirty)
        }
        redraw()
        reportPointer(p, pressure: pr)
    }

    override func mouseUp(with event: NSEvent) {
        if moving {
            moving = false
            if document.endMove() { onEdited?() }
            redraw()
            reportView()
            return
        }
        if selecting {
            selecting = false
            document.endSelectionDrag(clickRadius: 3 / viewport.zoom)
            reportView()
            return
        }
        if sampling { sampling = false; return }
        guard strokeActive else { return }
        strokeActive = false
        ringPressure = nil
        updateBrushCursor()
        if document.endStroke() { onEdited?() }
    }

    /// Escape while dragging out a selection cancels it and keeps the selection that was there.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, moving {
            moving = false
            if let area = document.cancelMove() { renderer.upload(area) }
            redraw()
            reportView()
            return
        }
        if event.keyCode == 53, selecting {
            selecting = false
            document.cancelSelectionDrag()
            reportView()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        reportPointer(point(of: event), pressure: nil)
    }

    // MARK: navigation. Pinch zooms, twist rotates, two-finger scroll pans, Command + scroll zooms.

    override func magnify(with event: NSEvent) {
        viewport.applyZoom(factor: 1 + Double(event.magnification), about: point(of: event))
        redraw()
        reportView()
    }

    override func rotate(with event: NSEvent) {
        // NSEvent.rotation is counter-clockwise degrees; Viewport rotation is clockwise radians.
        // The sign has not been checked on a real trackpad. Flip it here if the canvas turns the wrong way.
        viewport.applyRotation(delta: -Double(event.rotation) * .pi / 180, about: point(of: event))
        redraw()
        reportView()
    }

    override func scrollWheel(with event: NSEvent) {
        let scale = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
        if event.modifierFlags.contains(.command) {
            viewport.applyZoom(factor: exp(Double(event.scrollingDeltaY) * scale * 0.005), about: point(of: event))
        } else {
            viewport.pan(byView: Vec2(Double(event.scrollingDeltaX) * scale, Double(event.scrollingDeltaY) * scale))
        }
        redraw()
        reportView()
    }

    /// Re-flatten the whole canvas, after a layer was shown, hidden, moved, deleted or changed in opacity.
    func refreshAll() {
        renderer.upload(document.fullRect)
        redraw()
    }

    /// Called when the brush, tool or colour changed from outside the canvas (the side panel).
    func brushDidChange() { reportView(); updateBrushCursor() }

    // MARK: menu actions (reached through the responder chain)

    @objc func undo(_ sender: Any?) {
        guard !strokeActive, !moving, let rect = document.undo() else { return }
        renderer.upload(rect)
        redraw()
        onEdited?()
    }

    @objc func redo(_ sender: Any?) {
        guard !strokeActive, !moving, let rect = document.redo() else { return }
        renderer.upload(rect)
        redraw()
        onEdited?()
    }

    @objc func newLayer(_ sender: Any?) { document.addLayer() }
    @objc func removeLayer(_ sender: Any?) { document.deleteActiveLayer() }
    @objc func duplicateLayer(_ sender: Any?) { document.duplicateActiveLayer() }
    @objc func mergeLayerDown(_ sender: Any?) { document.mergeActiveLayerDown() }
    @objc func clearLayer(_ sender: Any?) { document.clearActiveLayer() }
    @objc func toggleLayerLock(_ sender: Any?) {
        document.setLayerLocked(document.activeIndex, !document.activeLayer.info.locked)
    }
    @objc func toggleAlphaLock(_ sender: Any?) {
        document.setLayerAlphaLock(document.activeIndex, !document.activeLayer.info.alphaLock)
    }

    @objc(copy:) func copySelection(_ sender: Any?) {
        guard let clip = document.copySelection() else {
            NSSound.beep()
            return
        }
        ClipboardBridge.write(clip)
        onStatus?("Copied \(clip.width) x \(clip.height) px")
    }

    @objc(cut:) func cutSelection(_ sender: Any?) {
        guard !strokeActive, !moving, let clip = document.cutSelection() else {
            NSSound.beep()
            return
        }
        ClipboardBridge.write(clip)
        onEdited?()
        onStatus?("Cut \(clip.width) x \(clip.height) px")
    }

    @objc(paste:) func pasteClip(_ sender: Any?) {
        guard !strokeActive, !moving, let item = ClipboardBridge.read(), document.paste(item.clip, inPlace: item.fromThisApp) else {
            NSSound.beep()
            return
        }
        onEdited?()
        reportView()
    }

    @objc func selectEverything(_ sender: Any?) { document.selectAll() }
    @objc func clearSelection(_ sender: Any?) { document.deselect() }
    @objc func invertSelection(_ sender: Any?) { document.invertSelection() }

    @objc func zoomIn(_ sender: Any?) { zoomAtCentre(1.25) }
    @objc func zoomOut(_ sender: Any?) { zoomAtCentre(0.8) }

    @objc func fitCanvas(_ sender: Any?) {
        viewport.fit(canvasWidth: Double(document.canvasWidth), canvasHeight: Double(document.canvasHeight))
        redraw()
        reportView()
    }

    /// One canvas pixel per screen pixel.
    @objc func actualSize(_ sender: Any?) {
        let scale = Double(window?.backingScaleFactor ?? 1)
        let centre = Vec2(viewport.viewSize.x / 2, viewport.viewSize.y / 2)
        viewport.applyZoom(factor: (1 / scale) / viewport.zoom, about: centre)
        redraw()
        reportView()
    }

    @objc func selectPaint(_ sender: Any?) { document.tool = .paint; reportView() }
    @objc func selectErase(_ sender: Any?) { document.tool = .erase; reportView() }
    @objc func selectSmudge(_ sender: Any?) { document.tool = .smudge; reportView() }
    @objc func selectEyedropper(_ sender: Any?) { document.tool = .eyedropper; reportView() }
    @objc func selectFill(_ sender: Any?) { document.tool = .fill; reportView() }
    @objc func selectRectangleTool(_ sender: Any?) { document.tool = .selectRect; reportView() }
    @objc func selectEllipseTool(_ sender: Any?) { document.tool = .selectEllipse; reportView() }
    @objc func selectMoveTool(_ sender: Any?) { document.tool = .move; reportView() }
    @objc func swapColors(_ sender: Any?) { document.swapColors() }

    /// [ and ] change the size by 5 percent, as in the shortcut list (recon, src 5).
    @objc func brushSmaller(_ sender: Any?) { document.brushSize = max(1, document.brushSize * 0.95); reportView() }
    @objc func brushLarger(_ sender: Any?) { document.brushSize = min(1000, document.brushSize / 0.95); reportView() }

    private func zoomAtCentre(_ factor: Double) {
        viewport.applyZoom(factor: factor, about: Vec2(viewport.viewSize.x / 2, viewport.viewSize.y / 2))
        redraw()
        reportView()
    }

    // MARK: status text

    private func reportView() {
        let zoomPercent = Int((viewport.zoom * 100).rounded())
        let tool = document.tool.label
        onStatus?("\(tool)   size \(Int(document.brushSize.rounded())) px   zoom \(zoomPercent)%")
    }

    private func reportMove(dx: Int, dy: Int) {
        onStatus?("Move   x \(dx >= 0 ? "+" : "")\(dx)   y \(dy >= 0 ? "+" : "")\(dy) px   Esc cancels")
    }

    private func reportSelectionDrag() {
        guard let d = document.selectionDrag else { return }
        let r = SelectionGeometry.rect(from: d.start, to: d.current, width: document.canvasWidth, height: document.canvasHeight)
        onStatus?("\(document.tool.label)   \(r.width) x \(r.height) px")
    }

    private func reportPointer(_ p: Vec2, pressure: Double?) {
        lastPointer = p
        updateBrushCursor()
        let c = viewport.viewToCanvas(p)
        let zoomPercent = Int((viewport.zoom * 100).rounded())
        var text = "x \(Int(c.x.rounded()))  y \(Int(c.y.rounded()))   zoom \(zoomPercent)%   size \(Int(document.brushSize.rounded())) px"
        if let pr = pressure { text += "   pressure \(String(format: "%.2f", pr))" }
        onStatus?(text)
    }
}

extension CanvasView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return document.canUndo && !strokeActive && !moving
        case #selector(redo(_:)): return document.canRedo && !strokeActive && !moving
        case #selector(selectPaint(_:)): item.state = document.tool == .paint ? .on : .off; return true
        case #selector(selectErase(_:)): item.state = document.tool == .erase ? .on : .off; return true
        case #selector(selectSmudge(_:)): item.state = document.tool == .smudge ? .on : .off; return true
        case #selector(selectEyedropper(_:)): item.state = document.tool == .eyedropper ? .on : .off; return true
        case #selector(selectFill(_:)): item.state = document.tool == .fill ? .on : .off; return true
        case #selector(selectRectangleTool(_:)): item.state = document.tool == .selectRect ? .on : .off; return true
        case #selector(selectEllipseTool(_:)): item.state = document.tool == .selectEllipse ? .on : .off; return true
        case #selector(selectMoveTool(_:)): item.state = document.tool == .move ? .on : .off; return true
        case #selector(copySelection(_:)): return document.canCopy && !strokeActive && !moving
        case #selector(cutSelection(_:)): return document.canCopy && document.canPaint && !strokeActive && !moving
        case #selector(pasteClip(_:)): return ClipboardBridge.hasImage && document.canAddLayer && !strokeActive && !moving
        case #selector(selectEverything(_:)), #selector(invertSelection(_:)): return !strokeActive
        case #selector(clearSelection(_:)): return document.hasSelection && !strokeActive
        case #selector(removeLayer(_:)): return document.canDeleteLayer && !strokeActive
        case #selector(newLayer(_:)), #selector(duplicateLayer(_:)): return document.canAddLayer && !strokeActive
        case #selector(mergeLayerDown(_:)): return document.canMergeDown && !strokeActive
        case #selector(clearLayer(_:)): return document.canPaint && !strokeActive
        case #selector(toggleLayerLock(_:)): item.state = document.activeLayer.info.locked ? .on : .off; return !strokeActive
        case #selector(toggleAlphaLock(_:)): item.state = document.activeLayer.info.alphaLock ? .on : .off; return !strokeActive
        default: return true
        }
    }
}
