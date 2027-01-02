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
    /// Mit jedem Foto eine Tiefenkarte aufnehmen, aus der die Entwicklung die Schärfentiefe rechnet.
    /// Nicht zusammen mit `dual`.
    var depth = false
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
    /// Ob das Gerät an dieser Seite eine Kamera mit Tiefenmessung hat.
    var supportsDepth = false
    /// Ob die laufende Session mit jedem Foto eine Tiefenkarte liefert.
    var capturesDepth = false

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

    /// Zeiten am Einstellrad, längste zuerst: bis 10 s, dann die klassische Reihe bis zur kürzesten Zeit des Sensors.
    /// Zeiten jenseits der längsten Einzelbelichtung des Sensors rechnet die App aus mehreren Bildern zusammen.
    var shutterSteps: [Double] {
        let classic = ExposureFormat.classicShutterSpeeds.filter { $0 >= exposureDurationRange.lowerBound * 0.98 }
        return ExposureFormat.longShutterSpeeds + (classic.isEmpty ? [1.0 / 60] : classic)
    }

    /// Wie viele Einzelbilder eine Zeit braucht.
    func frameCount(for duration: Double) -> Int {
        max(1, Int((duration / max(exposureDurationRange.upperBound, 0.001) - 0.02).rounded(.up)))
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

/// Ablauf einer Langzeitbelichtung, wie die Kamera ihn ausführt.
struct LongExposurePlan: Equatable, Sendable {
    var frames: Int
    var frameDuration: Double
    var iso: Float
    /// Um so viele Blendenstufen wird das Bild zu hell, weil die ISO nicht weiter sinken kann.
    var overexposure: Double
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
    /// Ob die Datei eine Tiefenkarte enthält.
    var hasDepth = false
}

/// Helligkeitsstufen des Dauerlichts.
/// Helligkeit des Dauerlichts in zehn Stufen; 0 ist aus.
struct TorchLevel: Equatable, Sendable {
    static let steps = 10
    static let off = TorchLevel(step: 0)
    static let full = TorchLevel(step: steps)

    let step: Int

    init(step: Int) {
        self.step = min(max(step, 0), Self.steps)
    }

    /// Anteil der vollen Helligkeit.
    var fraction: Float { Float(step) / Float(Self.steps) }

    var title: String { step == 0 ? "Aus" : "\(step)" }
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
