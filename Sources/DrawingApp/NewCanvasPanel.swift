import AppKit

struct NewCanvasRequest {
    var name: String
    var preset: CanvasPreset
}

/// S02: pick a size and a name. The slice offers two square presets.
enum NewCanvasPanel {
    static func run() -> NewCanvasRequest? {
        let alert = NSAlert()
        alert.messageText = "New canvas"
        alert.informativeText = "Pick a size. The size can't be changed after the canvas is created in this version."
        alert.addButton(withTitle: "Create canvas")
        alert.addButton(withTitle: "Cancel")

        let name = NSTextField(string: "Untitled")
        let size = NSPopUpButton(frame: .zero, pullsDown: false)
        size.addItems(withTitles: CanvasPreset.all.map { $0.name })

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 330, height: 64))
        let nameLabel = NSTextField(labelWithString: "Name")
        let sizeLabel = NSTextField(labelWithString: "Size")
        nameLabel.frame = NSRect(x: 0, y: 40, width: 60, height: 20)
        name.frame = NSRect(x: 64, y: 38, width: 266, height: 24)
        sizeLabel.frame = NSRect(x: 0, y: 6, width: 60, height: 20)
        size.frame = NSRect(x: 64, y: 3, width: 266, height: 26)
        [nameLabel, name, sizeLabel, size].forEach { container.addSubview($0) }
        alert.accessoryView = container
        alert.window.initialFirstResponder = name

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let index = max(0, size.indexOfSelectedItem)
        return NewCanvasRequest(name: sanitised(name.stringValue), preset: CanvasPreset.all[index])
    }

    /// A file name: no slashes or colons, never empty.
    static func sanitised(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\")
        let cleaned = raw.components(separatedBy: bad).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : cleaned
    }
}
