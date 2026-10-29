import AppKit

/// A thin ring drawn over the canvas that shows how big the brush is, so you can see the size before you
/// draw. It ignores the mouse, so clicks and strokes go straight through to the canvas below.
final class BrushCursorView: NSView {
    private var centre = CGPoint.zero
    private var diameter: CGFloat = 0
    private var erasing = false

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func area(_ c: CGPoint, _ d: CGFloat) -> NSRect {
        let r = max(d, 4) / 2 + 4
        return NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
    }

    /// Only the old and new ring areas are redrawn, so moving the pointer stays cheap even with a huge brush.
    func update(centre: CGPoint, diameter: CGFloat, erasing: Bool) {
        setNeedsDisplay(area(self.centre, self.diameter))
        self.centre = centre
        self.diameter = diameter
        self.erasing = erasing
        setNeedsDisplay(area(centre, diameter))
    }

    override func draw(_ dirtyRect: NSRect) {
        // A dot at the exact pointer position, so the tiniest brush is still easy to find.
        let d = max(diameter, 0)
        if d >= 4 {
            let ring = NSBezierPath(ovalIn: NSRect(x: centre.x - d / 2, y: centre.y - d / 2, width: d, height: d))
            ring.lineWidth = 3
            NSColor.black.withAlphaComponent(0.55).setStroke()
            ring.stroke()
            ring.lineWidth = 1.5
            (erasing ? NSColor.systemRed : NSColor.white).setStroke()
            ring.stroke()
        }
        let dot = NSBezierPath(ovalIn: NSRect(x: centre.x - 2, y: centre.y - 2, width: 4, height: 4))
        NSColor.white.setFill()
        dot.fill()
        NSColor.black.withAlphaComponent(0.7).setStroke()
        dot.lineWidth = 1
        dot.stroke()
    }

    override func isAccessibilityElement() -> Bool { false }
}
