import AppKit
import BrushKit
import CanvasKit

/// One row of the layer list: a visibility toggle and the name. Click selects; double-click renames.
private final class LayerRowView: NSView {
    var onSelect: (() -> Void)?
    var onToggleVisible: (() -> Void)?
    var onRename: ((String) -> Void)?
    private let eye = NSButton()
    let nameField = NSTextField(labelWithString: "")
    private let selected: Bool

    init(name: String, visible: Bool, selected: Bool, opacity: Double, locked: Bool = false, alphaLock: Bool = false) {
        self.selected = selected
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.sm

        eye.setButtonType(.toggle)
        eye.isBordered = false
        eye.image = NSImage(systemSymbolName: visible ? "eye" : "eye.slash", accessibilityDescription: visible ? "Hide layer" : "Show layer")
        eye.imagePosition = .imageOnly
        eye.contentTintColor = visible ? Tokens.NS.text : Tokens.NS.textMuted
        eye.target = self
        eye.action = #selector(eyePressed)
        eye.toolTip = visible ? "Hide layer" : "Show layer"
        eye.translatesAutoresizingMaskIntoConstraints = false

        var label = name
        if locked { label += "  \u{1F512}" }
        if alphaLock { label += "  \u{03B1}" }
        if opacity < 1 { label += "   \(Int((opacity * 100).rounded()))%" }
        nameField.stringValue = label
        nameField.font = NSFont.systemFont(ofSize: Tokens.TypeSize.body, weight: selected ? .semibold : .regular)
        nameField.textColor = visible ? Tokens.NS.text : Tokens.NS.textMuted
        nameField.lineBreakMode = .byTruncatingTail
        nameField.translatesAutoresizingMaskIntoConstraints = false
        pendingName = name

        addSubview(eye)
        addSubview(nameField)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Tokens.Layout.minHit + Tokens.Space.s2),
            eye.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s3),
            eye.centerYAnchor.constraint(equalTo: centerYAnchor),
            eye.widthAnchor.constraint(equalToConstant: 24),
            nameField.leadingAnchor.constraint(equalTo: eye.trailingAnchor, constant: Tokens.Space.s3),
            nameField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Space.s3),
            nameField.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityLabel("Layer \(name)")
        setAccessibilityRole(.button)
        setAccessibilitySelected(selected)
    }

    required init?(coder: NSCoder) {
        fatalError("LayerRowView is created in code")
    }

    private var pendingName = ""

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = (self.selected ? Tokens.NS.accentMuted : NSColor.clear).cgColor
        }
    }

    @objc private func eyePressed() { onToggleVisible?() }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            beginRename()
        } else {
            onSelect?()
        }
    }

    private func beginRename() {
        guard let window = window else { return }
        let alert = NSAlert()
        alert.messageText = "Rename layer"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: pendingName)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.onRename?(field.stringValue) }
        }
        alert.window.makeFirstResponder(field)
    }
}

/// The side panel: brush size and opacity, colour, and the layer list. It only talks to the document;
/// the document tells it when to redraw.
final class InspectorView: NSView, NSTextFieldDelegate {
    private let document: DrawingDocument

    private let sizeSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let sizeValue = NSTextField(labelWithString: "")
    private let opacitySlider = NSSlider(value: 1, minValue: 0.01, maxValue: 1, target: nil, action: nil)
    private let opacityValue = NSTextField(labelWithString: "")
    private var toolButtons: [NSButton] = []
    private static let toolList: [(tool: Tool, symbol: String)] = [
        (.paint, "paintbrush.pointed"), (.erase, "eraser"), (.smudge, "hand.point.up.left"),
        (.eyedropper, "eyedropper"), (.fill, "drop"),
        (.selectRect, "rectangle.dashed"), (.selectEllipse, "circle.dashed"),
        (.move, "arrow.up.and.down.and.arrow.left.and.right"),
    ]
    private let pressureCheck = NSButton(checkboxWithTitle: "Pressure changes size", target: nil, action: nil)

    private let sbView = SaturationBrightnessView()
    private let hueBar = HueBarView()
    private let hexField = NSTextField()
    private let currentSwatch = NSView()
    private let recentRow = NSStackView()
    private var hsb = HSB(h: 0, s: 0, b: 0)

    private let layerList = NSStackView()
    private let layerOpacitySlider = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let layerOpacityValue = NSTextField(labelWithString: "")
    private let addButton = NSButton()
    private let deleteButton = NSButton()
    private let upButton = NSButton()
    private let downButton = NSButton()
    private let duplicateButton = NSButton()
    private let mergeButton = NSButton(title: "Merge Down", target: nil, action: nil)
    private let clearButton = NSButton(title: "Clear", target: nil, action: nil)
    private let lockCheck = NSButton(checkboxWithTitle: "Lock", target: nil, action: nil)
    private let alphaCheck = NSButton(checkboxWithTitle: "Alpha lock", target: nil, action: nil)
    private let blendPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private static let minSize = 1.0
    private static let maxSize = 500.0

    init(document: DrawingDocument) {
        self.document = document
        super.init(frame: .zero)
        wantsLayer = true
        build()
        refreshBrush()
        refreshLayers()
        RecentColors.shared.onChange = { [weak self] in self?.refreshRecent() }
        refreshRecent()
    }

    required init?(coder: NSCoder) {
        fatalError("InspectorView is created in code")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = Tokens.NS.surface.cgColor
            self.currentSwatch.layer?.borderColor = Tokens.NS.borderInput.cgColor
        }
    }

    // MARK: building

    private func header(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text.uppercased())
        l.font = NSFont.systemFont(ofSize: Tokens.TypeSize.caption, weight: .semibold)
        l.textColor = Tokens.NS.textMuted
        return l
    }

    private func sliderRow(title: String, slider: NSSlider, value: NSTextField) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: Tokens.TypeSize.label, weight: .medium)
        label.textColor = Tokens.NS.text
        label.setContentHuggingPriority(.required, for: .horizontal)
        value.font = NSFont.monospacedSystemFont(ofSize: Tokens.TypeSize.value, weight: .medium)
        value.textColor = Tokens.NS.textMuted
        value.alignment = .right
        value.setContentHuggingPriority(.required, for: .horizontal)
        value.widthAnchor.constraint(equalToConstant: 48).isActive = true
        slider.setAccessibilityLabel(title)
        let row = NSStackView(views: [label, slider, value])
        row.orientation = .horizontal
        row.spacing = Tokens.Space.s3
        row.alignment = .centerY
        label.widthAnchor.constraint(equalToConstant: 52).isActive = true
        return row
    }

    private func iconButton(_ b: NSButton, symbol: String, label: String, action: Selector) {
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        b.imagePosition = .imageOnly
        b.bezelStyle = .texturedRounded
        b.target = self
        b.action = action
        b.toolTip = label
        b.setAccessibilityLabel(label)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: Tokens.Layout.primaryHit).isActive = true
        b.heightAnchor.constraint(equalToConstant: Tokens.Layout.primaryHit - 4).isActive = true
    }

    private func build() {
        sizeSlider.target = self
        sizeSlider.action = #selector(sizeChanged)
        opacitySlider.target = self
        opacitySlider.action = #selector(opacityChanged)
        pressureCheck.target = self
        pressureCheck.action = #selector(pressureToggled)
        layerOpacitySlider.target = self
        layerOpacitySlider.action = #selector(layerOpacityChanged)

        sbView.onChange = { [weak self] s, b in
            guard let self = self else { return }
            self.hsb.s = s
            self.hsb.b = b
            self.applyHSB()
        }
        hueBar.onChange = { [weak self] h in
            guard let self = self else { return }
            self.hsb.h = h
            self.applyHSB()
        }
        sbView.translatesAutoresizingMaskIntoConstraints = false
        hueBar.translatesAutoresizingMaskIntoConstraints = false
        sbView.heightAnchor.constraint(equalToConstant: 150).isActive = true
        hueBar.heightAnchor.constraint(equalToConstant: 16).isActive = true

        currentSwatch.wantsLayer = true
        currentSwatch.layer?.cornerRadius = Tokens.Radius.sm
        currentSwatch.layer?.borderWidth = 1
        currentSwatch.translatesAutoresizingMaskIntoConstraints = false
        currentSwatch.widthAnchor.constraint(equalToConstant: 32).isActive = true
        currentSwatch.heightAnchor.constraint(equalToConstant: 32).isActive = true
        currentSwatch.setAccessibilityElement(true)
        currentSwatch.setAccessibilityLabel("Current colour")

        hexField.font = NSFont.monospacedSystemFont(ofSize: Tokens.TypeSize.value, weight: .medium)
        hexField.placeholderString = "#RRGGBB"
        hexField.delegate = self
        hexField.target = self
        hexField.action = #selector(hexEntered)
        hexField.setAccessibilityLabel("Hex colour")
        let hexRow = NSStackView(views: [currentSwatch, hexField])
        hexRow.orientation = .horizontal
        hexRow.spacing = Tokens.Space.s3
        hexRow.alignment = .centerY

        recentRow.orientation = .horizontal
        recentRow.spacing = Tokens.Space.s2
        recentRow.alignment = .centerY

        layerList.orientation = .vertical
        layerList.alignment = .leading
        layerList.spacing = Tokens.Space.s1
        layerList.distribution = .fill

        iconButton(addButton, symbol: "plus", label: "Add layer", action: #selector(addLayer))
        iconButton(deleteButton, symbol: "trash", label: "Delete layer", action: #selector(deleteLayer))
        iconButton(upButton, symbol: "arrow.up", label: "Move layer up", action: #selector(moveLayerUp))
        iconButton(downButton, symbol: "arrow.down", label: "Move layer down", action: #selector(moveLayerDown))
        iconButton(duplicateButton, symbol: "plus.square.on.square", label: "Duplicate layer", action: #selector(duplicateLayer))
        let layerButtons = NSStackView(views: [addButton, duplicateButton, deleteButton, upButton, downButton])
        layerButtons.orientation = .horizontal
        layerButtons.spacing = Tokens.Space.s2

        for b in [mergeButton, clearButton] {
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.target = self
        }
        mergeButton.action = #selector(mergeDown)
        clearButton.action = #selector(clearLayerPressed)
        mergeButton.toolTip = "Mix this layer into the one below"
        clearButton.toolTip = "Erase everything on this layer"
        let layerActions = NSStackView(views: [mergeButton, clearButton])
        layerActions.orientation = .horizontal
        layerActions.spacing = Tokens.Space.s2

        lockCheck.target = self
        lockCheck.action = #selector(lockToggled)
        alphaCheck.target = self
        alphaCheck.action = #selector(alphaLockToggled)
        alphaCheck.toolTip = "Paint only where the layer already has colour"
        let lockRow = NSStackView(views: [lockCheck, alphaCheck])
        lockRow.orientation = .horizontal
        lockRow.spacing = Tokens.Space.s4

        blendPopup.addItems(withTitles: BlendMode.allCases.map { $0.displayName })
        blendPopup.target = self
        blendPopup.action = #selector(blendChanged)
        blendPopup.setAccessibilityLabel("Blend mode")
        let blendLabel = NSTextField(labelWithString: "Blend")
        blendLabel.font = NSFont.systemFont(ofSize: Tokens.TypeSize.label, weight: .medium)
        blendLabel.textColor = Tokens.NS.text
        let blendRow = NSStackView(views: [blendLabel, blendPopup])
        blendRow.orientation = .horizontal
        blendRow.spacing = Tokens.Space.s3
        blendRow.alignment = .centerY

        let layerOpacityRow = sliderRow(title: "Opacity", slider: layerOpacitySlider, value: layerOpacityValue)

        let brushRows = [
            sliderRow(title: "Size", slider: sizeSlider, value: sizeValue),
            sliderRow(title: "Opacity", slider: opacitySlider, value: opacityValue),
            pressureCheck,
        ]

        toolButtons = Self.toolList.enumerated().map { i, entry -> NSButton in
            let b = NSButton()
            iconButton(b, symbol: entry.symbol, label: entry.tool.label, action: #selector(toolPressed(_:)))
            b.setButtonType(.pushOnPushOff)
            b.tag = i
            return b
        }
        let toolRow = NSStackView(views: Array(toolButtons[0..<5]))
        toolRow.orientation = .horizontal
        toolRow.spacing = Tokens.Space.s2
        let selectRow = NSStackView(views: Array(toolButtons[5...]))
        selectRow.orientation = .horizontal
        selectRow.spacing = Tokens.Space.s2

        var views: [NSView] = [header("Tool"), toolRow, selectRow, header("Brush")]
        views += brushRows
        views += [header("Colour"), sbView, hueBar, hexRow, recentRow,
                  header("Layers"), layerButtons, layerActions, layerList, layerOpacityRow, blendRow, lockRow]

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Tokens.Space.s3
        stack.setCustomSpacing(Tokens.Space.s5, after: selectRow)
        stack.setCustomSpacing(Tokens.Space.s5, after: brushRows[1])
        stack.setCustomSpacing(Tokens.Space.s5, after: recentRow)
        stack.edgeInsets = NSEdgeInsets(top: Tokens.Space.s5, left: Tokens.Space.s4,
                                        bottom: Tokens.Space.s5, right: Tokens.Space.s4)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Everything that should fill the panel's width.
        for v in brushRows + [sbView, hueBar, layerList, layerOpacityRow] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Tokens.Space.s4).isActive = true
        }

        let flipped = FlippedView()
        flipped.translatesAutoresizingMaskIntoConstraints = false
        flipped.addSubview(stack)
        let scroll = NSScrollView()
        scroll.documentView = flipped
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            flipped.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            flipped.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            flipped.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: flipped.trailingAnchor),
            stack.topAnchor.constraint(equalTo: flipped.topAnchor),
            stack.bottomAnchor.constraint(equalTo: flipped.bottomAnchor),
        ])
    }

    // MARK: brush and colour

    /// Size slider is on a square-root scale so small sizes are easy to reach.
    private func sliderPosition(forSize size: Double) -> Double {
        let lo = Self.minSize.squareRoot(), hi = Self.maxSize.squareRoot()
        return (size.squareRoot() - lo) / (hi - lo)
    }

    private func size(forSliderPosition p: Double) -> Double {
        let lo = Self.minSize.squareRoot(), hi = Self.maxSize.squareRoot()
        let r = lo + p * (hi - lo)
        return min(Self.maxSize, max(Self.minSize, r * r))
    }

    /// Bring the controls in line with the document (after a [ ] key, a tool change or a colour change).
    func refreshBrush() {
        for (i, b) in toolButtons.enumerated() { b.state = Self.toolList[i].tool == document.tool ? .on : .off }
        sizeSlider.doubleValue = sliderPosition(forSize: min(Self.maxSize, document.brushSize))
        sizeValue.stringValue = "\(Int(document.brushSize.rounded())) px"
        opacitySlider.doubleValue = document.brushOpacity
        pressureCheck.state = document.pressureSizing ? .on : .off
        opacityValue.stringValue = "\(Int((document.brushOpacity * 100).rounded()))%"
        let current = HSB(document.color)
        // Keep the hue the person chose when the colour is grey or black, where hue is undefined.
        if current.s > 0 && current.b > 0 { hsb.h = current.h }
        hsb.s = current.s
        hsb.b = current.b
        sbView.hue = hsb.h
        sbView.saturation = hsb.s
        sbView.brightness = hsb.b
        hueBar.hue = hsb.h
        hexField.stringValue = document.color.hex
        let c = document.color
        currentSwatch.layer?.backgroundColor = NSColor(displayP3Red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255,
                                                       blue: CGFloat(c.b) / 255, alpha: 1).cgColor
    }

    @objc private func sizeChanged() {
        document.brushSize = size(forSliderPosition: sizeSlider.doubleValue).rounded()
    }

    @objc private func pressureToggled() {
        document.pressureSizing = pressureCheck.state == .on
    }

    @objc private func opacityChanged() {
        document.brushOpacity = (opacitySlider.doubleValue * 100).rounded() / 100
    }

    private func applyHSB() {
        document.color = hsb.paintColor
    }

    @objc private func hexEntered() {
        if let c = PaintColor(hex: hexField.stringValue) {
            document.color = c
        } else {
            hexField.stringValue = document.color.hex
            NSSound.beep()
        }
    }

    func refreshRecent() {
        for v in recentRow.arrangedSubviews { recentRow.removeArrangedSubview(v); v.removeFromSuperview() }
        for color in RecentColors.shared.colors {
            let s = SwatchButton(color: color, size: 24)
            s.target = self
            s.action = #selector(recentPressed(_:))
            recentRow.addArrangedSubview(s)
        }
        recentRow.isHidden = RecentColors.shared.colors.isEmpty
    }

    @objc private func recentPressed(_ sender: SwatchButton) {
        document.color = sender.paintColor
    }

    // MARK: layers

    /// Rebuild the list. The top layer is shown first, like every other drawing app.
    func refreshLayers() {
        for v in layerList.arrangedSubviews { layerList.removeArrangedSubview(v); v.removeFromSuperview() }
        for index in document.layers.indices.reversed() {
            let layer = document.layers[index]
            let row = LayerRowView(name: layer.info.name, visible: layer.info.visible,
                                   selected: index == document.activeIndex, opacity: layer.info.opacity,
                                   locked: layer.info.locked, alphaLock: layer.info.alphaLock)
            row.onSelect = { [weak self] in self?.document.selectLayer(index) }
            row.onToggleVisible = { [weak self] in self?.document.setLayerVisible(index, !layer.info.visible) }
            row.onRename = { [weak self] name in self?.document.renameLayer(index, to: name) }
            row.translatesAutoresizingMaskIntoConstraints = false
            layerList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: layerList.widthAnchor).isActive = true
        }
        let o = document.activeLayer.info.opacity
        layerOpacitySlider.doubleValue = o
        layerOpacityValue.stringValue = "\(Int((o * 100).rounded()))%"
        let active = document.activeLayer.info
        lockCheck.state = active.locked ? .on : .off
        alphaCheck.state = active.alphaLock ? .on : .off
        if let i = BlendMode.allCases.firstIndex(of: BlendMode(name: active.blendMode)) { blendPopup.selectItem(at: i) }
        addButton.isEnabled = document.canAddLayer
        duplicateButton.isEnabled = document.canAddLayer
        mergeButton.isEnabled = document.canMergeDown
        clearButton.isEnabled = document.canPaint
        deleteButton.isEnabled = document.canDeleteLayer
        upButton.isEnabled = document.canMoveActiveLayerUp
        downButton.isEnabled = document.canMoveActiveLayerDown
    }

    @objc private func duplicateLayer() { document.duplicateActiveLayer() }
    @objc private func mergeDown() { document.mergeActiveLayerDown() }
    @objc private func clearLayerPressed() { document.clearActiveLayer() }
    @objc private func lockToggled() { document.setLayerLocked(document.activeIndex, lockCheck.state == .on) }
    @objc private func alphaLockToggled() { document.setLayerAlphaLock(document.activeIndex, alphaCheck.state == .on) }
    @objc private func blendChanged() {
        let i = blendPopup.indexOfSelectedItem
        guard i >= 0, i < BlendMode.allCases.count else { return }
        document.setLayerBlend(document.activeIndex, BlendMode.allCases[i])
    }

    @objc private func toolPressed(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < Self.toolList.count else { return }
        document.tool = Self.toolList[sender.tag].tool
        refreshBrush()
    }

    @objc private func addLayer() { document.addLayer() }
    @objc private func deleteLayer() { document.deleteActiveLayer() }
    @objc private func moveLayerUp() { document.moveActiveLayer(up: true) }
    @objc private func moveLayerDown() { document.moveActiveLayer(up: false) }

    @objc private func layerOpacityChanged() {
        document.setLayerOpacity(document.activeIndex, (layerOpacitySlider.doubleValue * 100).rounded() / 100)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
