import SwiftUI

/// Die acht Projektfarben. Andere Farben kommen in der App nicht vor.
enum Palette {
    static let carbon = Color(hex: 0x101110)
    static let graphite = Color(hex: 0x202120)
    static let gunmetal = Color(hex: 0x383A38)
    static let ivory = Color(hex: 0xEFECE3)
    static let silver = Color(hex: 0xA6A7A2)
    /// Das Rot des Logos: Anzeigen im Leuchtrahmen, Markierung in der Leiste, Warnungen.
    static let signalRed = Color(hex: 0xC53C3B)
    /// Von Hand gesetzte Werte im Leuchtrahmen. Rot heißt Automatik, Orange heißt gesetzt.
    static let amber = Color(hex: 0xE8912D)
    static let paper = Color(hex: 0xE9E4D8)
    static let brass = Color(hex: 0xAE9464)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// Erscheinungsbild des Gehäuses.
struct Theme: Equatable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case black, silver
        var id: String { rawValue }
        var title: String { self == .black ? "Black body" : "Silver body" }
        var theme: Theme { self == .black ? .black : .silver }
    }

    let body: Color
    let panel: Color
    let ink: Color
    let dim: Color
    let line: Color
    let fill: Color

    static let black = Theme(
        body: Palette.carbon, panel: Palette.graphite, ink: Palette.ivory, dim: Palette.silver,
        line: Palette.ivory.opacity(0.14), fill: Palette.ivory.opacity(0.07)
    )
    static let silver = Theme(
        body: Color(hex: 0xC9CAC5), panel: Color(hex: 0xBABBB6), ink: Palette.carbon, dim: Color(hex: 0x4C4E4C),
        line: Palette.carbon.opacity(0.2), fill: Palette.carbon.opacity(0.07)
    )
    /// Über dem Livebild gilt immer helle Schrift.
    static let overImage = Theme(
        body: Palette.carbon, panel: Palette.graphite, ink: Palette.ivory, dim: Palette.ivory.opacity(0.66),
        line: Palette.ivory.opacity(0.3), fill: Palette.ivory.opacity(0.12)
    )
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme.black
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Abstände in Punkten: 4 / 8 / 12 / 16 / 24 / 32 / 48.
enum Spacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
    /// Kleinste Tippfläche.
    static let touch: CGFloat = 44
}

/// SF Pro mit tabellarischen Ziffern für alle technischen Anzeigen.
enum Typography {
    static let readout = Font.system(size: 20, weight: .medium).monospacedDigit()
    static let value = Font.system(size: 15, weight: .medium).monospacedDigit()
    static let control = Font.system(size: 14, weight: .medium).monospacedDigit()
    static let label = Font.system(size: 12, weight: .medium)
    static let tag = Font.system(size: 12, weight: .medium).monospacedDigit()
}

/// Bewegungen: weich einschwingend, nie verspielt.
enum Motion {
    static let settle = Animation.spring(response: 0.55, dampingFraction: 0.86)
    static let quick = Animation.spring(response: 0.32, dampingFraction: 0.8)
    static let fade = Animation.easeOut(duration: 0.25)
}
