import Foundation

/// Rückkamera oder Frontkamera.
enum CameraPosition: String, Codable, Sendable {
    case back, front

    var other: CameraPosition { self == .back ? .front : .back }
    var title: String { self == .back ? "Rückkamera" : "Frontkamera" }
}

/// Welche Kamera den Sucher speist und ob beide gleichzeitig auslösen.
struct CameraSetup: Equatable, Sendable {
    var position = CameraPosition.back
    /// Beide Kameras lösen gleichzeitig aus. Der Sucher zeigt weiter die Kamera aus `position`.
    var dual = false
}

/// Was die aktive Kamera im aktiven Format tatsächlich kann. Wird zur Laufzeit am Gerät abgefragt, nie angenommen.
struct CameraCapabilities: Equatable, Sendable {
    var deviceName: String
    var setup = CameraSetup()
    /// Kleinbildäquivalente Brennweite, aus dem gemeldeten Bildwinkel berechnet.
    var baseFocalLength: Double
    /// Größte Fotoabmessungen des aktiven Formats, in Sensorausrichtung (quer).
    var maxPhotoWidth: Int
    var maxPhotoHeight: Int
    var isoRange: ClosedRange<Float>
    var exposureDurationRange: ClosedRange<Double>
    var biasRange: ClosedRange<Float>
    var supportsHEVC: Bool
    var supportsCustomExposure = false
    var supportsManualFocus = false
    /// Ob das Gerät Camera Control anbietet und die Session die Bedienelemente angenommen hat.
    var supportsCameraControl = false
    /// Dauerlicht der Rückkamera.
    var hasTorch = false
    /// Ob das Gerät beide Kameras gleichzeitig betreiben kann.
    var supportsDualCapture = false
    /// Brennweite der zweiten Kamera bei gleichzeitiger Aufnahme.
    var secondaryBaseFocalLength: Double?

    /// Abmessungen im Hochformat.
    var portraitPixelWidth: Int { min(maxPhotoWidth, maxPhotoHeight) }
    var portraitPixelHeight: Int { max(maxPhotoWidth, maxPhotoHeight) }

    /// Seitenverhältnis des Sensorbilds im Hochformat.
    var sensorAspect: Double {
        portraitPixelHeight > 0 ? Double(portraitPixelWidth) / Double(portraitPixelHeight) : 0.75
    }

    /// Kleinbildäquivalent aus dem horizontalen Bildwinkel: die lange Sensorseite entspricht 36 mm.
    static func equivalentFocalLength(horizontalFieldOfViewDegrees fov: Double) -> Double {
        guard fov > 1, fov < 179 else { return 26 }
        return 18.0 / tan(fov * .pi / 360)
    }

    /// Klassische Zeiten, die das Gerät tatsächlich belichten kann.
    var shutterSteps: [Double] {
        let steps = ExposureFormat.classicShutterSpeeds.filter {
            $0 >= exposureDurationRange.lowerBound * 0.98 && $0 <= exposureDurationRange.upperBound * 1.02
        }
        return steps.isEmpty ? [1.0 / 60] : steps
    }

    /// ISO-Stufen innerhalb des Sensorbereichs.
    var isoSteps: [Float] {
        let steps = ExposureFormat.isoSeries.filter { isoRange.contains($0) }
        return steps.isEmpty ? [isoRange.lowerBound] : steps
    }
}

/// Aktuelle Messwerte der Kamera.
struct ExposureReading: Equatable, Sendable {
    var iso: Float
    var duration: Double
    /// Abweichung der Messung vom Zielwert in Blendenstufen.
    var offset: Float
    /// Fokusposition 0 (nah) bis 1 (fern).
    var lensPosition: Float = 0

    static let zero = ExposureReading(iso: 0, duration: 0, offset: 0)
}

/// Belichtungssteuerung. `nil` übernimmt den aktuellen Wert der Kamera.
enum ExposureCommand: Sendable {
    case automatic
    case custom(duration: Double?, iso: Float?)
}

/// Eingaben über Camera Control.
enum CameraControlEvent: Sendable {
    case focalIndex(Int)
    case bias(Float)
}

/// Ergebnis einer Aufnahme: die unveränderte Datei und ihre realen Aufnahmewerte.
struct CapturedPhoto: Sendable {
    let data: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let iso: Double?
    let exposureTime: Double?
    let fileExtension: String
    var camera = CameraPosition.back
}

/// Helligkeitsstufen des Dauerlichts.
enum TorchLevel: Float, CaseIterable, Identifiable, Sendable {
    case off = 0, low = 0.25, medium = 0.5, full = 1

    var id: Float { rawValue }

    var title: String {
        switch self {
        case .off: "Aus"
        case .low: "25 %"
        case .medium: "50 %"
        case .full: "100 %"
        }
    }
}

enum CameraError: LocalizedError {
    case noCamera
    case cannotConfigure
    case noPhotoData
    case notRunning
    case dualUnavailable

    var errorDescription: String? {
        switch self {
        case .noCamera: "Keine Kamera gefunden. Im Simulator gibt es kein Livebild."
        case .cannotConfigure: "Die Kamera ließ sich nicht einrichten."
        case .noPhotoData: "Die Kamera hat kein Bild geliefert. Bitte erneut auslösen."
        case .notRunning: "Die Kamera läuft noch nicht."
        case .dualUnavailable: "Dieses Gerät kann die beiden Kameras nicht gleichzeitig betreiben."
        }
    }
}
