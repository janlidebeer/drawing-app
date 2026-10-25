import AppKit
import UniformTypeIdentifiers

/// Starts the app, owns the open windows and handles the File menu.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var controllers: [DocumentWindowController] = []
    private var gallery: GalleryWindowController?

    /// Artwork folders use this extension. A placeholder until the app is named (replica-brand).
    static let fileExtension = "artpkg"

    // MARK: launch and quit

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Deliver every pen and mouse event instead of merging fast ones, so strokes keep their detail.
        NSEvent.isMouseCoalescingEnabled = false
        NSApp.mainMenu = MenuBuilder.build(target: self)
        NSApp.activate(ignoringOtherApps: true)
        showGallery(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for c in controllers where !c.saveNow() { return .terminateCancel }
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showGallery(nil) }
        return true
    }

    // MARK: File menu

    @objc func showGallery(_ sender: Any?) {
        if gallery == nil {
            let g = GalleryWindowController()
            g.onNew = { [weak self] in self?.newDocument(nil) }
            g.onOpenFile = { [weak self] in self?.openDocument(nil) }
            g.onOpen = { [weak self] url in self?.open(url) }
            gallery = g
        }
        gallery?.reload()
        gallery?.showWindow(nil)
        gallery?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func newDocument(_ sender: Any?) {
        guard let request = NewCanvasPanel.run() else { return }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = request.name
        panel.allowedContentTypes = [UTType(filenameExtension: Self.fileExtension) ?? .data]
        panel.prompt = "Create canvas"
        panel.message = "Choose where to keep this artwork. It saves by itself from now on."
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension != Self.fileExtension { url.appendPathExtension(Self.fileExtension) }

        do {
            // The panel has already asked the user whether to replace an existing artwork.
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            let doc = try DrawingDocument.create(title: request.name, preset: request.preset, at: url)
            show(doc)
        } catch {
            present(error, title: "Couldn't create the canvas")
        }
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.message = "Choose an artwork (a .\(Self.fileExtension) folder)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    @objc func saveDocument(_ sender: Any?) {
        frontController?.saveNow()
    }

    @objc func exportPNG(_ sender: Any?) {
        frontController?.exportPNG()
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        open(url)
    }

    @objc private func clearRecents(_ sender: Any?) {
        NSDocumentController.shared.clearRecentDocuments(nil)
        gallery?.reload()
    }

    // MARK: opening and showing

    private var frontController: DocumentWindowController? {
        NSApp.keyWindow?.windowController as? DocumentWindowController
    }

    func open(_ url: URL) {
        if let existing = controllers.first(where: { $0.document.url == url }) {
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        do {
            show(try DrawingDocument.open(at: url))
        } catch {
            present(error, title: "Couldn't open \"\(url.deletingPathExtension().lastPathComponent)\"")
        }
    }

    private func show(_ doc: DrawingDocument) {
        let controller = DocumentWindowController(document: doc)
        controller.onClose = { [weak self] closed in
            self?.controllers.removeAll { $0 === closed }
            self?.gallery?.reload()
        }
        controllers.append(controller)
        NSDocumentController.shared.noteNewRecentDocumentURL(doc.url)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        gallery?.reload()
    }

    private func present(_ error: Error, title: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: menu state

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(saveDocument(_:)), #selector(exportPNG(_:)):
            return frontController != nil
        default:
            return true
        }
    }

    /// Fills the Open Recent submenu each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let urls = NSDocumentController.shared.recentDocumentURLs
        if urls.isEmpty {
            let none = NSMenuItem(title: "No Recent Artworks", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
            return
        }
        for url in urls {
            let item = NSMenuItem(title: url.deletingPathExtension().lastPathComponent,
                                  action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(clearRecents(_:)), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
    }
}
