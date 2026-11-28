import AppKit
import CanvasKit

/// Draws the selection's outline over the canvas, and the shape being dragged out. Black under white dashes,
/// so it can be seen on any colour. It ignores the mouse, so clicks go through to the canvas below.
final class SelectionOutlineView: NSView {
    private var viewport = Viewport(viewSize: Vec2(1, 1))
    private var segments: [OutlineSegment] = []
    private var preview: (a: Vec2, b: Vec2, ellipse: Bool)?
    /// How far the outline is shifted while the selected pixels are being moved, in canvas pixels.
    private var offset = Vec2(0, 0)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    func update(viewport: Viewport, segments: [OutlineSegment], preview: (a: Vec2, b: Vec2, ellipse: Bool)?,
                offset: Vec2 = Vec2(0, 0)) {
        self.viewport = viewport
        self.offset = offset
        self.segments = segments
        self.preview = preview
        needsDisplay = true
    }

    /// Where a canvas point (plus the move offset) appears in the view. The canvas itself is drawn with the same
    /// viewport, so the outline and the pixels stay together at any zoom and rotation.
    static func viewPoint(x: Double, y: Double, offset: Vec2, viewport: Viewport) -> NSPoint {
        let v = viewport.canvasToView(Vec2(x + offset.x, y + offset.y))
        return NSPoint(x: v.x, y: v.y)
    }

    private func point(_ x: Double, _ y: Double) -> NSPoint {
        Self.viewPoint(x: x, y: y, offset: offset, viewport: viewport)
    }

    override func draw(_ dirtyRect: NSRect) {
        if !segments.isEmpty {
            let path = NSBezierPath()
            for s in segments {
                path.move(to: point(Double(s.x0), Double(s.y0)))
                path.line(to: point(Double(s.x1), Double(s.y1)))
            }
            stroke(path)
        }
        if let p = preview {
            let path = NSBezierPath()
            if p.ellipse {
                let cx = (p.a.x + p.b.x) / 2, cy = (p.a.y + p.b.y) / 2
                let rx = abs(p.b.x - p.a.x) / 2, ry = abs(p.b.y - p.a.y) / 2
                let n = 96
                for i in 0...n {
                    let t = Double(i) / Double(n) * 2 * Double.pi
                    let pt = point(cx + rx * cos(t), cy + ry * sin(t))
                    if i == 0 { path.move(to: pt) } else { path.line(to: pt) }
                }
            } else {
                path.move(to: point(p.a.x, p.a.y))
                path.line(to: point(p.b.x, p.a.y))
                path.line(to: point(p.b.x, p.b.y))
                path.line(to: point(p.a.x, p.b.y))
            }
            path.close()
            stroke(path)
        }
    }

    private func stroke(_ path: NSBezierPath) {
        path.lineJoinStyle = .miter
        path.lineWidth = 2.5
        NSColor.black.withAlphaComponent(0.75).setStroke()
        path.stroke()
        guard let dashed = path.copy() as? NSBezierPath else { return }
        dashed.lineWidth = 1.5
        dashed.setLineDash([5, 5], count: 2, phase: 0)
        NSColor.white.setStroke()
        dashed.stroke()
    }
}
