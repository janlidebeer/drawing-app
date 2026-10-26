import AppKit

/// One row in the Gallery list: the artwork's name, and where it lives or why it can't be opened.
private final class GalleryCell: NSTableCellView {
    private let nameLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let thumbnail = NSImageView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        nameLabel.font = NSFont.systemFont(ofSize: Tokens.TypeSize.body, weight: .semibold)
        detailLabel.font = NSFont.systemFont(ofSize: Tokens.TypeSize.caption, weight: .medium)
        detailLabel.textColor = Tokens.NS.textMuted
        detailLabel.lineBreakMode = .byTruncatingMiddle
        let stack = NSStackView(views: [nameLabel, detailLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Tokens.Space.s1
        stack.translatesAutoresizingMaskIntoConstraints = false
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.wantsLayer = true
        thumbnail.layer?.cornerRadius = Tokens.Radius.sm
        thumbnail.layer?.masksToBounds = true
        thumbnail.layer?.borderWidth = 1
        thumbnail.layer?.borderColor = Tokens.NS.border.cgColor
        thumbnail.setAccessibilityLabel("Preview of the artwork")
        thumbnail.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumbnail)
        addSubview(stack)
        NSLayoutConstraint.activate([
            thumbnail.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s3),
            thumbnail.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbnail.widthAnchor.constraint(equalToConstant: 64),
            thumbnail.heightAnchor.constraint(equalToConstant: 64),
            stack.leadingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Tokens.Space.s3),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("GalleryCell is created in code")
    }

    func configure(url: URL) {
        let exists = FileManager.default.fileExists(atPath: url.path)
        nameLabel.stringValue = url.deletingPathExtension().lastPathComponent
        nameLabel.textColor = exists ? Tokens.NS.text : Tokens.NS.textMuted
        let thumbURL = url.appendingPathComponent("thumbnail.png")
        thumbnail.image = exists ? NSImage(contentsOf: thumbURL) : nil
        detailLabel.stringValue = exists ? url.deletingLastPathComponent().path : "Can't find this file. It may have been moved or deleted."
    }
}

/// S01 in the slice: the artworks you opened or made recently, with New canvas and Open. Stacks, search and drag-and-drop import are milestone 2a.
final class GalleryWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var onNew: (() -> Void)?
    var onOpenFile: (() -> Void)?
    var onOpen: ((URL) -> Void)?

    private let table = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "No artworks yet. Make a canvas to start drawing.")
    private var urls: [URL] = []

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Gallery"
        window.minSize = NSSize(width: 420, height: 360)
        window.center()
        super.init(window: window)
        window.delegate = self
        build(in: window)
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("GalleryWindowController is created in code")
    }

    private func build(in window: NSWindow) {
        let title = NSTextField(labelWithString: "Your artworks")
        title.font = NSFont(name: "Bricolage Grotesque", size: Tokens.TypeSize.display)
            ?? NSFont.systemFont(ofSize: Tokens.TypeSize.display, weight: .bold)
        title.textColor = Tokens.NS.text

        let newButton = NSButton(title: "New canvas", target: self, action: #selector(newPressed))
        newButton.bezelStyle = .rounded
        newButton.keyEquivalent = "\r"
        newButton.bezelColor = Tokens.NS.accent
        let openButton = NSButton(title: "Open…", target: self, action: #selector(openPressed))
        openButton.bezelStyle = .rounded

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("artwork"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 80
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelected)
        table.setAccessibilityLabel("Recent artworks")

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        emptyLabel.textColor = Tokens.NS.textMuted
        emptyLabel.alignment = .center

        let buttons = NSStackView(views: [newButton, openButton])
        buttons.orientation = .horizontal
        buttons.spacing = Tokens.Space.s3

        let root = NSStackView(views: [title, buttons, scroll])
        root.orientation = .vertical
        root.alignment = .leading
        root.distribution = .fill
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        title.setContentHuggingPriority(.defaultHigh, for: .vertical)
        buttons.setContentHuggingPriority(.defaultHigh, for: .vertical)
        root.spacing = Tokens.Space.s5
        root.edgeInsets = NSEdgeInsets(top: Tokens.Space.s6, left: Tokens.Space.s6,
                                       bottom: Tokens.Space.s6, right: Tokens.Space.s6)
        root.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(root)
        content.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -2 * Tokens.Space.s6),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
            emptyLabel.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: Tokens.Space.s6),
        ])
        window.contentView = content
    }

    func reload() {
        urls = NSDocumentController.shared.recentDocumentURLs
        table.reloadData()
        emptyLabel.isHidden = !urls.isEmpty
    }

    func windowDidBecomeKey(_ notification: Notification) { reload() }

    // MARK: actions

    @objc private func newPressed() { onNew?() }
    @objc private func openPressed() { onOpenFile?() }

    @objc private func openSelected() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < urls.count else { return }
        onOpen?(urls[row])
    }

    // MARK: table

    func numberOfRows(in tableView: NSTableView) -> Int { urls.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("galleryCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GalleryCell) ?? GalleryCell(identifier: id)
        cell.configure(url: urls[row])
        return cell
    }
}
