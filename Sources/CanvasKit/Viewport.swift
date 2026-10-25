import Foundation

/// Where the canvas sits in the window: zoom, rotation and which canvas point is at the view's centre.
/// View coordinates are points with the origin at the top left and y pointing down, like the canvas,
/// so the view must be flipped. Rotation is in radians, clockwise on screen when positive.
/// Mirrors `Viewport` in tools/refmodel.py.
public struct Viewport: Equatable {
    public static let minZoom = 0.02
    public static let maxZoom = 64.0

    public var viewSize: Vec2
    public private(set) var zoom: Double
    public private(set) var rotation: Double
    /// The canvas point shown at the centre of the view.
    public private(set) var center: Vec2

    public init(viewSize: Vec2, zoom: Double = 1, rotation: Double = 0, center: Vec2 = Vec2(0, 0)) {
        self.viewSize = viewSize
        self.zoom = min(max(zoom, Self.minZoom), Self.maxZoom)
        self.rotation = rotation
        self.center = center
    }

    private static func rotate(_ v: Vec2, by a: Double) -> Vec2 {
        let c = cos(a)
        let s = sin(a)
        return Vec2(c * v.x - s * v.y, s * v.x + c * v.y)
    }

    public func canvasToView(_ p: Vec2) -> Vec2 {
        let r = Self.rotate((p - center) * zoom, by: rotation)
        return Vec2(viewSize.x / 2 + r.x, viewSize.y / 2 + r.y)
    }

    public func viewToCanvas(_ v: Vec2) -> Vec2 {
        let r = Self.rotate(Vec2(v.x - viewSize.x / 2, v.y - viewSize.y / 2), by: -rotation)
        return center + r / zoom
    }

    /// x' = a*x + c*y + tx, y' = b*x + d*y + ty, from canvas pixels to view points.
    public var affine: (a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        let c = cos(rotation)
        let s = sin(rotation)
        let tx = viewSize.x / 2 - zoom * (c * center.x - s * center.y)
        let ty = viewSize.y / 2 - zoom * (s * center.x + c * center.y)
        return (zoom * c, zoom * s, -zoom * s, zoom * c, tx, ty)
    }

    private mutating func keepFixed(canvasPoint: Vec2, atView viewPoint: Vec2) {
        let r = Self.rotate(Vec2(viewPoint.x - viewSize.x / 2, viewPoint.y - viewSize.y / 2), by: -rotation)
        center = canvasPoint - r / zoom
    }

    /// Zoom by `factor`, keeping the canvas point under `viewPoint` where it is.
    public mutating func applyZoom(factor: Double, about viewPoint: Vec2) {
        let p = viewToCanvas(viewPoint)
        zoom = min(max(zoom * factor, Self.minZoom), Self.maxZoom)
        keepFixed(canvasPoint: p, atView: viewPoint)
    }

    public mutating func applyRotation(delta: Double, about viewPoint: Vec2) {
        let p = viewToCanvas(viewPoint)
        rotation += delta
        keepFixed(canvasPoint: p, atView: viewPoint)
    }

    /// Move the content by a finger delta in view points. Works at any rotation.
    public mutating func pan(byView delta: Vec2) {
        let r = Self.rotate(delta, by: -rotation)
        center = center - r / zoom
    }

    /// Fit the whole canvas in the view, unrotated, with a margin in points.
    public mutating func fit(canvasWidth: Double, canvasHeight: Double, margin: Double = 24) {
        rotation = 0
        let z = min((viewSize.x - 2 * margin) / canvasWidth, (viewSize.y - 2 * margin) / canvasHeight)
        zoom = min(max(z, Self.minZoom), Self.maxZoom)
        center = Vec2(canvasWidth / 2, canvasHeight / 2)
    }

    public mutating func resize(to newSize: Vec2) {
        viewSize = newSize
    }
}
