// Generated from tokens.json by gen_tokens.py. Do not edit by hand.
// NOT COMPILED: written on a Linux machine with no Swift toolchain. Build it in Xcode and fix any compile errors.
import SwiftUI
import AppKit

enum Tokens {

    // MARK: Colour (dynamic: follows the macOS appearance)
    enum Colour {
        static let bg = dynamic(light: 0xE6E6E6, dark: 0x1E1E1E)
        static let surface = dynamic(light: 0xF6F6F6, dark: 0x272727)
        static let surfaceRaised = dynamic(light: 0xFFFFFF, dark: 0x323232)
        static let border = dynamic(light: 0xD2D2D2, dark: 0x3C3C3C)
        static let borderInput = dynamic(light: 0x767676, dark: 0x8C8C8C)
        static let text = dynamic(light: 0x1C1C1C, dark: 0xEDEDED)
        static let textMuted = dynamic(light: 0x5E5E5E, dark: 0xA6A6A6)
        static let accent = dynamic(light: 0xF2B84B, dark: 0xF2B84B)
        static let accentUi = dynamic(light: 0x8F6200, dark: 0xF2B84B)
        static let onAccent = dynamic(light: 0x1A1A1A, dark: 0x1A1A1A)
        static let accentMuted = dynamic(light: 0xF7E3B5, dark: 0x3A3322)
        static let danger = dynamic(light: 0xC62F2F, dark: 0xFF6B6B)
        static let success = dynamic(light: 0x1F7A4D, dark: 0x5CC98F)
        static let warning = dynamic(light: 0xA8510F, dark: 0xE8873A)
        static let checkerA = dynamic(light: 0xFFFFFF, dark: 0xFFFFFF)
        static let checkerB = dynamic(light: 0xE6E6E6, dark: 0xE6E6E6)
    }

    // MARK: Colour for AppKit and Metal code (NSColor, dynamic: follows the macOS appearance)
    enum NS {
        static let bg = dynamicNS(light: 0xE6E6E6, dark: 0x1E1E1E)
        static let surface = dynamicNS(light: 0xF6F6F6, dark: 0x272727)
        static let surfaceRaised = dynamicNS(light: 0xFFFFFF, dark: 0x323232)
        static let border = dynamicNS(light: 0xD2D2D2, dark: 0x3C3C3C)
        static let borderInput = dynamicNS(light: 0x767676, dark: 0x8C8C8C)
        static let text = dynamicNS(light: 0x1C1C1C, dark: 0xEDEDED)
        static let textMuted = dynamicNS(light: 0x5E5E5E, dark: 0xA6A6A6)
        static let accent = dynamicNS(light: 0xF2B84B, dark: 0xF2B84B)
        static let accentUi = dynamicNS(light: 0x8F6200, dark: 0xF2B84B)
        static let onAccent = dynamicNS(light: 0x1A1A1A, dark: 0x1A1A1A)
        static let accentMuted = dynamicNS(light: 0xF7E3B5, dark: 0x3A3322)
        static let danger = dynamicNS(light: 0xC62F2F, dark: 0xFF6B6B)
        static let success = dynamicNS(light: 0x1F7A4D, dark: 0x5CC98F)
        static let warning = dynamicNS(light: 0xA8510F, dark: 0xE8873A)
        static let checkerA = dynamicNS(light: 0xFFFFFF, dark: 0xFFFFFF)
        static let checkerB = dynamicNS(light: 0xE6E6E6, dark: 0xE6E6E6)
    }

    // MARK: Type (points)
    enum TypeStyle {
        static let caption: Font = .system(size: 11, weight: .medium)   // line 14
        static let label: Font = .system(size: 12, weight: .medium)   // line 16
        static let body: Font = .system(size: 13, weight: .regular)   // line 18
        static let bodyStrong: Font = .system(size: 13, weight: .semibold)   // line 18
        static let title: Font = .system(size: 15, weight: .semibold)   // line 20
        static let heading: Font = .system(size: 20, weight: .semibold)   // line 26
        static let display: Font = .custom("Bricolage Grotesque", size: 32)   // line 36
        static let value: Font = .system(size: 12, weight: .medium, design: .monospaced)   // line 16
    }

    // MARK: Type sizes in points, for AppKit code that builds NSFont directly
    enum TypeSize {
        static let caption: CGFloat = 11
        static let label: CGFloat = 12
        static let body: CGFloat = 13
        static let bodyStrong: CGFloat = 13
        static let title: CGFloat = 15
        static let heading: CGFloat = 20
        static let display: CGFloat = 32
        static let value: CGFloat = 12
    }

    // MARK: Spacing and radius
    enum Space {
        static let s0: CGFloat = 0
        static let s1: CGFloat = 2
        static let s2: CGFloat = 4
        static let s3: CGFloat = 8
        static let s4: CGFloat = 12
        static let s5: CGFloat = 16
        static let s6: CGFloat = 24
        static let s7: CGFloat = 32
        static let s8: CGFloat = 48
    }
    enum Radius {
        static let sm: CGFloat = 5
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
        static let pill: CGFloat = 999
    }

    // MARK: Motion (seconds). Check NSWorkspace.shared.accessibilityDisplayShouldReduceMotion before animating.
    enum Motion {
        static let fast = 0.1
        static let base = 0.16
        static let slow = 0.24
    }

    // MARK: Layout (points)
    enum Layout {
        static let docTabs: CGFloat = 32
        static let toolOptionsBar: CGFloat = 44
        static let toolRail: CGFloat = 48
        static let statusBar: CGFloat = 24
        static let inspectorDefault: CGFloat = 296
        static let inspectorMin: CGFloat = 248
        static let inspectorMax: CGFloat = 420
        static let minHit: CGFloat = 28
        static let primaryHit: CGFloat = 32
        static let toolRailButton: CGFloat = 40
        static let layerRow: CGFloat = 48
        static let layerThumb: CGFloat = 36
        static let windowMinWidth: CGFloat = 960
        static let windowMinHeight: CGFloat = 640
    }
}

// MARK: helpers

private func dynamicNS(light: UInt32, dark: UInt32) -> NSColor {
    NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor(srgbHex: isDark ? dark : light)
    }
}

private func dynamic(light: UInt32, dark: UInt32) -> Color {
    Color(nsColor: dynamicNS(light: light, dark: dark))
}

private extension NSColor {
    convenience init(srgbHex hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}
