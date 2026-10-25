import Foundation

public struct Stamp: Equatable {
    public var x: Double
    public var y: Double
    public var radius: Double
    public init(x: Double, y: Double, radius: Double) {
        self.x = x
        self.y = y
        self.radius = radius
    }
}

/// Turns a path of points into evenly spaced stamps. The distance walked since the last stamp is
/// carried across segments, so cutting a path into many short pieces (as mouse events do) puts the
/// stamps in exactly the same places as one long piece. Mirrors `StampPlanner` in tools/refmodel.py.
public struct StampPlanner {
    private let settings: BrushSettings
    private var last: (x: Double, y: Double, p: Double)?
    private var carry = 0.0
    private var spacing = 1.0

    public init(settings: BrushSettings) {
        self.settings = settings
    }

    public var distanceSinceLastStamp: Double { carry }

    public mutating func begin(x: Double, y: Double, pressure: Double) -> [Stamp] {
        let r = settings.radius(pressure: pressure)
        last = (x, y, pressure)
        carry = 0
        spacing = settings.spacingPixels(radius: r)
        return [Stamp(x: x, y: y, radius: r)]
    }

    public mutating func append(x: Double, y: Double, pressure: Double) -> [Stamp] {
        guard let l = last else { return begin(x: x, y: y, pressure: pressure) }
        let dx = x - l.x
        let dy = y - l.y
        let length = (dx * dx + dy * dy).squareRoot()
        var out: [Stamp] = []
        var lastPos = -carry
        var next = lastPos + spacing
        while length > 0 && next <= length {
            let t = next / length
            let r = settings.radius(pressure: l.p + (pressure - l.p) * t)
            out.append(Stamp(x: l.x + dx * t, y: l.y + dy * t, radius: r))
            lastPos = next
            spacing = settings.spacingPixels(radius: r)
            next = lastPos + spacing
        }
        carry = length - lastPos
        last = (x, y, pressure)
        return out
    }
}
