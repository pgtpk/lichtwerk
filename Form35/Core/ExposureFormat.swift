import Foundation

/// Anzeigeformate für Belichtungswerte.
enum ExposureFormat {
    /// Klassische Zeitenreihe in Sekunden.
    static let classicShutterSpeeds: [Double] = [
        1, 1.0 / 2, 1.0 / 4, 1.0 / 8, 1.0 / 15, 1.0 / 30, 1.0 / 60, 1.0 / 125,
        1.0 / 250, 1.0 / 500, 1.0 / 1000, 1.0 / 2000, 1.0 / 4000, 1.0 / 8000
    ]

    /// Übliche ISO-Stufen. Welche davon der Sensor kann, bestimmt das Gerät.
    static let isoSeries: [Float] = [25, 32, 50, 64, 100, 125, 200, 400, 800, 1600, 3200, 6400, 12800]

    /// „1/125“, „1/90“, „2 s“. Werte nahe der klassischen Reihe werden auf sie gerundet, andere auf zwei Stellen.
    static func shutter(_ seconds: Double) -> String {
        guard seconds > 0, seconds.isFinite else { return "–" }
        if seconds >= 1 {
            let rounded = (seconds * 10).rounded() / 10
            return rounded == rounded.rounded() ? "\(Int(rounded)) s" : String(format: "%.1f s", rounded)
        }
        let reciprocal = 1 / seconds
        if let classic = classicShutterSpeeds.first(where: { abs(1 / $0 - reciprocal) < reciprocal * 0.04 }) {
            return "1/\(Int((1 / classic).rounded()))"
        }
        if reciprocal < 100 { return "1/\(Int(reciprocal.rounded()))" }
        let magnitude = pow(10, floor(log10(reciprocal)) - 1)
        return "1/\(Int((reciprocal / magnitude).rounded() * magnitude))"
    }

    /// „+0.3“, „−1.0“, „±0.0“.
    static func stops(_ value: Double) -> String {
        if abs(value) < 0.05 { return "±0.0" }
        return (value > 0 ? "+" : "−") + String(format: "%.1f", abs(value))
    }

    /// „ƒ2“, „ƒ2.8“, „ƒ11“.
    static func aperture(_ value: Double) -> String {
        value == value.rounded() ? "ƒ\(Int(value))" : String(format: "ƒ%.1f", value)
    }

    /// Längere Zeiten als diese rechnet die App aus mehreren Einzelbildern zusammen.
    static let longShutterSpeeds: [Double] = [10, 8, 4, 2]

    static func iso(_ value: Float) -> String {
        value > 0 ? "\(Int(value.rounded()))" : "–"
    }
}

/// Belichtungskorrektur in Drittelstufen von −3 bis +3.
enum ExposureBias {
    static let values: [Double] = (0...18).map { Double($0 - 9) / 3 }
    static let zeroIndex = 9
}
