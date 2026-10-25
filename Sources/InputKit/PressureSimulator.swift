import Foundation

/// Where a stroke sample came from.
public enum InputSource: Equatable {
    case mouse
    case tablet
}

/// One point of a stroke, in view points (not canvas pixels).
public struct StrokeSample: Equatable {
    public var x: Double
    public var y: Double
    /// 0...1. Real for a tablet, simulated for a mouse.
    public var pressure: Double
    public var tiltX: Double
    public var tiltY: Double
    /// Seconds. Only differences matter.
    public var time: Double
    public var source: InputSource

    public init(x: Double, y: Double, pressure: Double, tiltX: Double = 0, tiltY: Double = 0,
                time: Double, source: InputSource) {
        self.x = x
        self.y = y
        self.pressure = pressure
        self.tiltX = tiltX
        self.tiltY = tiltY
        self.time = time
        self.source = source
    }
}

/// A mouse has no pressure. This gives it some: slow strokes get thick, fast strokes get thin,
/// smoothed so the line width does not jitter. Mirrors `PressureSimulator` in tools/refmodel.py.
public struct PressureSimulator {
    public var minPressure: Double
    /// Speed in points per second at which pressure reaches `minPressure`.
    public var fastSpeed: Double
    /// 0...1, how fast the value follows the target.
    public var smoothing: Double
    public var initial: Double

    private var last: (x: Double, y: Double, t: Double)?
    private var value: Double

    public init(minPressure: Double = 0.3, fastSpeed: Double = 2000, smoothing: Double = 0.3, initial: Double = 0.6) {
        self.minPressure = minPressure
        self.fastSpeed = fastSpeed
        self.smoothing = smoothing
        self.initial = initial
        self.value = initial
    }

    public mutating func reset() {
        last = nil
        value = initial
    }

    public mutating func pressure(x: Double, y: Double, time: Double) -> Double {
        guard let l = last else {
            last = (x, y, time)
            value = initial
            return value
        }
        let dt = time - l.t
        last = (x, y, time)
        if dt <= 0 { return value }
        let dx = x - l.x
        let dy = y - l.y
        let speed = (dx * dx + dy * dy).squareRoot() / dt
        let target = 1.0 - (1.0 - minPressure) * min(speed / fastSpeed, 1.0)
        value += smoothing * (target - value)
        return value
    }
}

/// A pressure response curve through points sorted by x, both axes 0...1. Linear by default.
public struct PressureCurve: Equatable {
    public var points: [(x: Double, y: Double)]

    public static let linear = PressureCurve(points: [(0, 0), (1, 1)])

    public init(points: [(x: Double, y: Double)]) {
        precondition(points.count >= 2, "a curve needs at least two points")
        self.points = points
    }

    public func apply(_ pressure: Double) -> Double {
        let p = min(max(pressure, 0), 1)
        if p <= points[0].x { return points[0].y }
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            if p <= b.x {
                return b.x == a.x ? a.y : a.y + (b.y - a.y) * (p - a.x) / (b.x - a.x)
            }
        }
        return points[points.count - 1].y
    }

    public static func == (lhs: PressureCurve, rhs: PressureCurve) -> Bool {
        lhs.points.count == rhs.points.count
            && zip(lhs.points, rhs.points).allSatisfy { $0.x == $1.x && $0.y == $1.y }
    }
}
