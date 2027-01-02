import Foundation

/// Die Entwicklung einer Aufnahme als Parameter. Das Original wird nie verändert;
/// dieselben Werte und derselbe Korn-Seed ergeben immer dasselbe Bild.
struct DevelopmentSettings: Codable, Hashable, Sendable {
    var exposure: Double = 0
    var push: Double = 0
    var grade: Double = 0
    var black: Double = 0
    var shadows: Double = 0
    var highlights: Double = 0
    var microcontrast: Double = 0
    var grain: Double = 1
    var halation: Double = 1
    var vignette: Double = 0
    var temperature: Double = 0
    var saturation: Double = 1
    var filter: ColorFilter = .neutral
    /// Virtuelle Blende, mit der das Objektivprofil gerechnet wird. `nil` heißt Bezugsblende.
    var aperture: Double?
    /// Stelle im Bild (0…1), auf der die Schärfe liegt. `nil` heißt Bildmitte. Wirkt nur mit Tiefenkarte.
    var focusX: Double?
    var focusY: Double?
    /// Gemaltes Licht: abgewedelte und nachbelichtete Stellen. `nil` heißt keine.
    var light: LightMask?
    /// Ausschnitt und Drehung. `nil` heißt das ganze Bild.
    var reframe: Reframe?

    static let neutral = DevelopmentSettings()

    /// Alle Regler zurück auf Anfang; Filter, Blende und Schärfeebene gehören zur Aufnahme und bleiben.
    var cleared: DevelopmentSettings {
        DevelopmentSettings(filter: filter, aperture: aperture, focusX: focusX, focusY: focusY)
    }

    /// Ein Rezept auf diese Aufnahme: Es bringt den Look mit. Was zum einzelnen Bild gehört
    /// (Blende, Schärfeebene, Ausschnitt, gemaltes Licht), bleibt.
    func applying(_ recipe: DevelopmentSettings) -> DevelopmentSettings {
        var next = recipe
        next.aperture = aperture
        next.focusX = focusX
        next.focusY = focusY
        next.reframe = reframe
        next.light = light
        return next
    }
}

/// Die Regler der Dunkelkammer.
enum Adjustment: String, CaseIterable, Identifiable, Sendable {
    case exposure, push, grade, black, shadows, highlights, microcontrast, grain, halation, vignette, temperature, saturation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .exposure: "Belichtung"
        case .push: "Push / Pull"
        case .grade: "Gradation"
        case .black: "Schwarzpunkt"
        case .shadows: "Schatten"
        case .highlights: "Lichter"
        case .microcontrast: "Mikrokontrast"
        case .grain: "Korn"
        case .halation: "Halation"
        case .vignette: "Vignette"
        case .temperature: "Farbtemperatur"
        case .saturation: "Sättigung"
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .exposure, .push, .grade: -2...2
        case .black, .shadows, .highlights, .temperature: -1...1
        case .microcontrast: -0.3...0.8
        case .grain, .halation: 0...2
        case .vignette: -0.5...1
        case .saturation: 0...1.6
        }
    }

    var step: Double { self == .push ? 0.5 : 0.05 }

    /// Farbregler haben bei Schwarz-Weiß-Film keine Wirkung.
    var appliesToMonochrome: Bool { self != .saturation }

    func value(in settings: DevelopmentSettings) -> Double {
        switch self {
        case .exposure: settings.exposure
        case .push: settings.push
        case .grade: settings.grade
        case .black: settings.black
        case .shadows: settings.shadows
        case .highlights: settings.highlights
        case .microcontrast: settings.microcontrast
        case .grain: settings.grain
        case .halation: settings.halation
        case .vignette: settings.vignette
        case .temperature: settings.temperature
        case .saturation: settings.saturation
        }
    }

    func set(_ value: Double, in settings: inout DevelopmentSettings) {
        switch self {
        case .exposure: settings.exposure = value
        case .push: settings.push = value
        case .grade: settings.grade = value
        case .black: settings.black = value
        case .shadows: settings.shadows = value
        case .highlights: settings.highlights = value
        case .microcontrast: settings.microcontrast = value
        case .grain: settings.grain = value
        case .halation: settings.halation = value
        case .vignette: settings.vignette = value
        case .temperature: settings.temperature = value
        case .saturation: settings.saturation = value
        }
    }

    var neutralValue: Double { value(in: .neutral) }
}

/// Ein gespeichertes Entwicklungsrezept.
struct Recipe: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var settings: DevelopmentSettings
}
