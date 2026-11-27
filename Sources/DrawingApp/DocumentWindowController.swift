import AppKit
import UniformTypeIdentifiers

/// A thin bar under the canvas showing what the pointer and tools are doing. Surface colour comes from tokens.
private final class StatusBarView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("StatusBarView is created in code")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = Tokens.NS.surface.cgColor
        }
    }
}

/// One window per artwork (S04): the canvas, a status bar, autosave and PNG export.
final class DocumentWindowController: NSWindowController, NSWindowDelegate {
    let drawing: DrawingDocument
    var onClose: ((DocumentWindowController) -> Void)?

    private let canvas: CanvasView
    private let inspector: InspectorView
    private let statusLabel = NSTextField(labelWithString: "")
    private var autosaveTimer: Timer?
    private var statusResetTimer: Timer?
    private static let autosaveDelay: TimeInterval = 2

    init(document: DrawingDocument) {
        self.drawing = document
        self.canvas = CanvasView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), document: document)
        self.inspector = InspectorView(document: document)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = document.title
        window.representedURL = document.url
        window.minSize = NSSize(width: Tokens.Layout.windowMinWidth, height: Tokens.Layout.windowMinHeight)
        window.center()
        super.init(window: window)
        window.delegate = self
        buildContent(in: window)

        canvas.onEdited = { [weak self] in self?.documentDidChange() }
        canvas.onStatus = { [weak self] text in self?.statusLabel.stringValue = text }
        document.onBrushChanged = { [weak self] in
            self?.inspector.refreshBrush()
            self?.canvas.brushDidChange()
        }
        document.onSelectionChanged = { [weak self] in self?.canvas.selectionDidChange() }
        document.onLayersChanged = { [weak self] in
            self?.inspector.refreshLayers()
            self?.canvas.refreshAll()
            self?.documentDidChange()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("DocumentWindowController is created in code")
    }

    private func buildContent(in window: NSWindow) {
        let content = NSView()
        let bar = StatusBarView(frame: .zero)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        inspector.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.monospacedSystemFont(ofSize: Tokens.TypeSize.caption, weight: .medium)
        statusLabel.textColor = Tokens.NS.textMuted
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.stringValue = "Paint   size \(Int(drawing.brushSize)) px"

        bar.addSubview(statusLabel)
        content.addSubview(canvas)
        content.addSubview(inspector)
        content.addSubview(bar)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: inspector.leadingAnchor),
            canvas.topAnchor.constraint(equalTo: content.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: bar.topAnchor),
            inspector.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            inspector.topAnchor.constraint(equalTo: content.topAnchor),
            inspector.bottomAnchor.constraint(equalTo: bar.topAnchor),
            inspector.widthAnchor.constraint(equalToConstant: Tokens.Layout.inspectorDefault),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: Tokens.Layout.statusBar),
            statusLabel.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: Tokens.Space.s4),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: bar.trailingAnchor, constant: -Tokens.Space.s4),
            statusLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        window.contentView = content
        window.makeFirstResponder(canvas)
    }

    // MARK: autosave

    private func documentDidChange() {
        window?.isDocumentEdited = true
        autosaveTimer?.invalidate()
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: Self.autosaveDelay, repeats: false) { [weak self] _ in
            _ = self?.saveNow(thumbnail: false)
        }
    }

    /// Writes any unsaved changes. Returns false, after telling the user, if the save failed.
    @discardableResult
    func saveNow(thumbnail: Bool = true) -> Bool {
        autosaveTimer?.invalidate()
        autosaveTimer = nil
        guard drawing.isEdited else { return true }
        do {
            try drawing.save()
            if thumbnail { drawing.writeThumbnailIfStale() }
            window?.isDocumentEdited = false
            return true
        } catch {
            showSaveError(error)
            return false
        }
    }

    // MARK: export

    func exportPNG() {
        guard let window = window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(drawing.title).png"
        panel.prompt = "Export"
        panel.message = "Export the whole canvas as a PNG image."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self = self else { return }
            do {
                try self.drawing.exportPNG(to: url)
                self.flashStatus("Exported \(url.lastPathComponent)")
            } catch {
                self.showSaveError(error)
            }
        }
    }

    private func flashStatus(_ text: String) {
        statusLabel.stringValue = text
        statusResetTimer?.invalidate()
        statusResetTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.statusLabel.stringValue = "Paint   size \(Int(self.drawing.brushSize)) px"
        }
    }

    // MARK: window

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        saveNow()
    }

    func windowWillClose(_ notification: Notification) {
        autosaveTimer?.invalidate()
        statusResetTimer?.invalidate()
        onClose?(self)
    }

    private func showSaveError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't save \"\(drawing.title)\""
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
