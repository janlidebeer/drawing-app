import Foundation
import InputKit

public enum BrushKind: Equatable {
    case paint
    case erase
    case smudge
}

/// What the slice's single round brush can be told. Brush Studio (milestone 3) grows this.
public struct BrushSettings: Equatable {
    public var kind: BrushKind
    /// Diameter in canvas pixels at full pressure.
    public var size: Double
    /// 0 = soft all the way in, 1 = hard edge (always with a 1 px anti-aliased rim).
    public var hardness: Double
    /// Distance between stamps as a fraction of the stamp diameter.
    public var spacing: Double
    /// 0...1. The most a stroke can cover, however many stamps overlap.
    public var opacity: Double
    /// Size at pressure 0 as a fraction of `size`. 0 = pressure can shrink the line to nothing.
    public var minScale: Double
    /// 0...1. StreamLine: how strongly the pointer path is smoothed. 0 = off.
    public var smoothing: Double
    public var pressureCurve: PressureCurve
    /// Only change pixels that already have colour, and keep their transparency.
    public var alphaLock: Bool

    public init(kind: BrushKind = .paint, size: Double = 12, hardness: Double = 0.85, spacing: Double = 0.1,
                opacity: Double = 1, minScale: Double = 0.2, smoothing: Double = 0.2,
                pressureCurve: PressureCurve = .linear, alphaLock: Bool = false) {
        self.kind = kind
        self.size = size
        self.hardness = hardness
        self.spacing = spacing
        self.opacity = opacity
        self.minScale = minScale
        self.smoothing = smoothing
        self.pressureCurve = pressureCurve
        self.alphaLock = alphaLock
    }

    /// Stamp radius for a pressure. Never below half a pixel.
    public func radius(pressure: Double) -> Double {
        let scale = minScale + (1 - minScale) * pressureCurve.apply(pressure)
        return max(0.5, 0.5 * size * scale)
    }

    public func spacingPixels(radius: Double) -> Double {
        max(1, 2 * radius * spacing)
    }
}

/// An opaque colour in the working space (Display P3). Premultiplied form is (r, g, b, 255).
public struct PaintColor: Equatable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }
}
