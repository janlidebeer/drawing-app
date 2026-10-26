import AppKit
import BrushKit

/// Hue, saturation and brightness, all 0...1. The maths is plain, with no colour-space conversion: the
/// numbers are the Display P3 values the brush paints with.
struct HSB: Equatable {
    var h: Double
    var s: Double
    var b: Double

    init(h: Double, s: Double, b: Double) {
        self.h = h
        self.s = s
        self.b = b
    }

    init(_ c: PaintColor) {
        let r = Double(c.r) / 255, g = Double(c.g) / 255, bl = Double(c.b) / 255
        let mx = max(r, g, bl), mn = min(r, g, bl)
        let d = mx - mn
        var hue = 0.0
        if d > 0 {
            if mx == r { hue = ((g - bl) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { hue = (bl - r) / d + 2 }
            else { hue = (r - g) / d + 4 }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        self.init(h: hue, s: mx == 0 ? 0 : d / mx, b: mx)
    }

    var rgb: (Double, Double, Double) {
        let hh = (h - h.rounded(.down)) * 6
        let c = b * s
        let x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1))
        let m = b - c
        var r = 0.0, g = 0.0, bl = 0.0
        switch Int(hh) {
        case 0: (r, g, bl) = (c, x, 0)
        case 1: (r, g, bl) = (x, c, 0)
        case 2: (r, g, bl) = (0, c, x)
        case 3: (r, g, bl) = (0, x, c)
        case 4: (r, g, bl) = (x, 0, c)
        default: (r, g, bl) = (c, 0, x)
        }
        return (r + m, g + m, bl + m)
    }

    var paintColor: PaintColor {
        let (r, g, bl) = rgb
        func byte(_ v: Double) -> UInt8 { UInt8(min(255, max(0, (v * 255).rounded()))) }
        return PaintColor(r: byte(r), g: byte(g), b: byte(bl))
    }
}

/// Saturation (left to right) and brightness (bottom to top) for the current hue.
final class SaturationBrightnessView: NSView {
    var hue: Double = 0 { didSet { needsDisplay = true } }
    var saturation: Double = 0 { didSet { needsDisplay = true } }
    var brightness: Double = 0 { didSet { needsDisplay = true } }
    var onChange: ((Double, Double) -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: Tokens.Radius.sm, yRadius: Tokens.Radius.sm)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let pure = NSColor(deviceHue: CGFloat(hue), saturation: 1, brightness: 1, alpha: 1)
        NSGradient(starting: .white, ending: pure)?.draw(in: bounds, angle: 0)
        NSGradient(starting: NSColor.black.withAlphaComponent(0), ending: .black)?.draw(in: bounds, angle: 90)
        NSGraphicsContext.restoreGraphicsState()

        let p = NSPoint(x: CGFloat(saturation) * bounds.width, y: CGFloat(1 - brightness) * bounds.height)
        let ring = NSBezierPath(ovalIn: NSRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
        ring.lineWidth = 2
        NSColor.white.setStroke()
        ring.stroke()
        let inner = NSBezierPath(ovalIn: NSRect(x: p.x - 7.5, y: p.y - 7.5, width: 15, height: 15))
        inner.lineWidth = 1
        NSColor.black.withAlphaComponent(0.5).setStroke()
        inner.stroke()
    }

    override func mouseDown(with event: NSEvent) { update(event) }
    override func mouseDragged(with event: NSEvent) { update(event) }

    private func update(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let s = min(1, max(0, Double(p.x / max(bounds.width, 1))))
        let b = 1 - min(1, max(0, Double(p.y / max(bounds.height, 1))))
        saturation = s
        brightness = b
        onChange?(s, b)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Saturation and brightness" }
}

/// A rainbow bar for choosing the hue.
final class HueBarView: NSView {
    var hue: Double = 0 { didSet { needsDisplay = true } }
    var onChange: ((Double) -> Void)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let stops = (0...6).map { NSColor(deviceHue: CGFloat($0) / 6, saturation: 1, brightness: 1, alpha: 1) }
        NSGradient(colors: stops)?.draw(in: bounds, angle: 0)
        NSGraphicsContext.restoreGraphicsState()

        let x = CGFloat(hue) * bounds.width
        let knob = NSRect(x: min(max(x - 7, 0), bounds.width - 14), y: 1, width: 14, height: bounds.height - 2)
        let k = NSBezierPath(ovalIn: knob)
        k.lineWidth = 2
        NSColor.white.setStroke()
        k.stroke()
    }

    override func mouseDown(with event: NSEvent) { update(event) }
    override func mouseDragged(with event: NSEvent) { update(event) }

    private func update(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        hue = min(1, max(0, Double(p.x / max(bounds.width, 1))))
        onChange?(hue)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Hue" }
}

/// A small square of colour that can be clicked (the recent colours).
final class SwatchButton: NSButton {
    let paintColor: PaintColor

    init(color: PaintColor, size: CGFloat) {
        self.paintColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        isBordered = false
        title = ""
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.sm
        layer?.borderWidth = 1
        layer?.backgroundColor = NSColor(displayP3Red: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255,
                                         blue: CGFloat(color.b) / 255, alpha: 1).cgColor
        toolTip = color.hex
        setAccessibilityLabel("Colour \(color.hex)")
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("SwatchButton is created in code")
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.borderColor = Tokens.NS.borderInput.cgColor
        }
    }

    override var wantsUpdateLayer: Bool { true }
}
