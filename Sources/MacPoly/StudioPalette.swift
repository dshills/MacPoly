import AppKit
import SwiftUI

/// MacCad and MacPoly share workspace colors. These are local UI preferences
/// and never affect a scene's material, light, film or background settings.
public enum StudioAppearance: String, CaseIterable, Sendable {
    case system, light, dark, graphite, midnight, titanium, carbon, blueprint, nord, copper
    case alabaster, parchment, highContrast

    var title: String { self == .highContrast ? "High Contrast" : rawValue.capitalized }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light, .alabaster, .parchment: NSApp.appearance = NSAppearance(named: .aqua)
        case .highContrast: NSApp.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
        default: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func controlTint(scheme: ColorScheme) -> Color? { palette(scheme: scheme).accent }

    func palette(scheme: ColorScheme) -> StudioColors {
        switch self {
        case .system: return (scheme == .light ? Self.light : Self.dark).palette(scheme: scheme)
        case .light: return StudioColors(0xF6F7F9, 0xF2F4F7, 0xFAFBFD, 0x2563EB)
        case .dark: return StudioColors(0x16191F, 0x1B1F27, 0x12151B, 0x38BDF8)
        case .graphite: return StudioColors(0x14171C, 0x20242C, 0x101319, 0x58C7FF)
        case .midnight: return StudioColors(0x090E1A, 0x111C30, 0x060C19, 0x6DABFF)
        case .titanium: return StudioColors(0x292D32, 0x363B41, 0x22262B, 0xFFB84D)
        case .carbon: return StudioColors(0x0C0C0E, 0x19191C, 0x09090B, 0xBAF649)
        case .blueprint: return StudioColors(0x102C4C, 0x183C63, 0x0C2642, 0x64E8FF)
        case .nord: return StudioColors(0x2E3440, 0x3B4252, 0x272E39, 0x94D5E5)
        case .copper: return StudioColors(0x211C19, 0x302824, 0x171310, 0xFFA975)
        case .alabaster: return StudioColors(0xF5F5F2, 0xE9EAE7, 0xFEFEFB, 0x164EC0)
        case .parchment: return StudioColors(0xF4EFE4, 0xE8E1D3, 0xFFF9EE, 0x85470D)
        case .highContrast: return StudioColors(0x000000, 0x171717, 0x000000, 0xFFED00)
        }
    }
}

struct StudioColors: Sendable {
    let window, sidebar, field, accent: Color
    /// Text and symbols on top of a solid accent shape: black or white, whichever reads better.
    let onAccent: Color
    private let accentRGB, windowRGB, sidebarRGB: UInt32

    init(_ window: UInt32, _ sidebar: UInt32, _ field: UInt32, _ accent: UInt32) {
        func color(_ rgb: UInt32) -> Color {
            Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
        }
        self.window = color(window)
        self.sidebar = color(sidebar)
        self.field = color(field)
        self.accent = color(accent)
        self.onAccent = Self.luminance(accent) > 0.179 ? .black : .white
        accentRGB = accent
        windowRGB = window
        sidebarRGB = sidebar
    }

    var isLight: Bool { Self.luminance(windowRGB) > 0.4 }

    /// WCAG contrast between a solid accent shape and what is drawn on it.
    var accentContrast: Double {
        let accent = Self.luminance(accentRGB)
        return accent > 0.179 ? (accent + 0.05) / 0.05 : 1.05 / (accent + 0.05)
    }

    /// WCAG contrast between an accent shape and the panel behind it.
    var accentAgainstPanel: Double {
        let pair = [Self.luminance(accentRGB), Self.luminance(sidebarRGB)].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }

    /// Linear light at the top and bottom of the canvas behind the model, tinted by the window color.
    var backdrop: (top: SIMD3<Float>, bottom: SIMD3<Float>) {
        let base = Self.linear(windowRGB)
        if isLight { return (base * 0.62, base * 0.40) }
        let tint = SIMD3<Float>(0.034, 0.038, 0.046)
        return (base * 0.9 + tint * 1.5, base * 0.35 + tint * 0.32)
    }

    private static func linear(_ rgb: UInt32) -> SIMD3<Float> {
        func channel(_ shift: UInt32) -> Float {
            let value = Float((rgb >> shift) & 255) / 255
            return value <= 0.04045 ? value / 12.92 : powf((value + 0.055) / 1.055, 2.4)
        }
        return SIMD3(channel(16), channel(8), channel(0))
    }

    static func luminance(_ rgb: UInt32) -> Double {
        let c = linear(rgb)
        return Double(c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722)
    }
}
