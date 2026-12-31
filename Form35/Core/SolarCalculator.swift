import Foundation

/// Stand der Sonne am Himmel, in Grad.
struct SunPosition: Equatable, Sendable {
    /// Himmelsrichtung, im Uhrzeigersinn von Norden.
    var azimuth: Double
    /// Höhe über dem Horizont; negativ, wenn die Sonne untergegangen ist.
    var elevation: Double
}

/// Lichtphasen rund um Sonnenauf- und -untergang, bestimmt über die Höhe der Sonne.
enum SolarPhase: Sendable {
    /// Goldene Stunde: Sonne zwischen −4° und +6°.
    case golden
    /// Blaue Stunde: Sonne zwischen −6° und −4°.
    case blue

    var elevationRange: ClosedRange<Double> {
        switch self {
        case .golden: -4...6
        case .blue: -6 ... -4
        }
    }
}

struct SolarWindow: Equatable, Sendable {
    var start: Date
    var end: Date

    func contains(_ date: Date) -> Bool { date >= start && date < end }
}

/// Sonnenstand und Lichtphasen, vollständig auf dem Gerät gerechnet (Näherung nach NOAA, ohne Lichtbrechung).
/// Für die Zeiten von goldener und blauer Stunde reicht die Genauigkeit von etwa einer Minute.
enum SolarCalculator {
    static func position(at date: Date, latitude: Double, longitude: Double) -> SunPosition {
        func rad(_ degrees: Double) -> Double { degrees * .pi / 180 }
        func deg(_ radians: Double) -> Double { radians * 180 / .pi }
        func wrap(_ value: Double, _ modulus: Double) -> Double {
            let r = value.truncatingRemainder(dividingBy: modulus)
            return r < 0 ? r + modulus : r
        }

        let unix = date.timeIntervalSince1970
        let julianDay = unix / 86400 + 2440587.5
        let t = (julianDay - 2451545) / 36525

        let meanLongitude = wrap(280.46646 + t * (36000.76983 + 0.0003032 * t), 360)
        let meanAnomaly = 357.52911 + t * (35999.05029 - 0.0001537 * t)
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let centre = sin(rad(meanAnomaly)) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(rad(2 * meanAnomaly)) * (0.019993 - 0.000101 * t)
            + sin(rad(3 * meanAnomaly)) * 0.000289
        let omega = 125.04 - 1934.136 * t
        let apparentLongitude = meanLongitude + centre - 0.00569 - 0.00478 * sin(rad(omega))
        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = meanObliquity + 0.00256 * cos(rad(omega))
        let declination = asin(sin(rad(obliquity)) * sin(rad(apparentLongitude)))

        let y = pow(tan(rad(obliquity / 2)), 2)
        let equationOfTime = 4 * deg(
            y * sin(2 * rad(meanLongitude))
            - 2 * eccentricity * sin(rad(meanAnomaly))
            + 4 * eccentricity * y * sin(rad(meanAnomaly)) * cos(2 * rad(meanLongitude))
            - 0.5 * y * y * sin(4 * rad(meanLongitude))
            - 1.25 * eccentricity * eccentricity * sin(2 * rad(meanAnomaly))
        )

        let minutesUTC = wrap(unix, 86400) / 60
        let trueSolarTime = wrap(minutesUTC + equationOfTime + 4 * longitude, 1440)
        let hourAngle = trueSolarTime / 4 - 180

        let lat = rad(latitude)
        let cosZenith = sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(rad(hourAngle))
        let zenith = acos(min(max(cosZenith, -1), 1))
        let elevation = 90 - deg(zenith)

        let denominator = cos(lat) * sin(zenith)
        var azimuth = 180.0
        if abs(denominator) > 1e-6 {
            let cosAzimuth = min(max((sin(lat) * cos(zenith) - sin(declination)) / denominator, -1), 1)
            let angle = deg(acos(cosAzimuth))
            azimuth = hourAngle > 0 ? wrap(angle + 180, 360) : wrap(540 - angle, 360)
        }
        return SunPosition(azimuth: azimuth, elevation: elevation)
    }

    /// Das laufende oder das nächste Fenster einer Lichtphase innerhalb der kommenden 36 Stunden.
    /// `nil`, wenn es in dieser Zeit keines gibt, etwa im Polarsommer.
    static func window(_ phase: SolarPhase, from date: Date, latitude: Double, longitude: Double) -> SolarWindow? {
        let range = phase.elevationRange
        func inside(_ moment: Date) -> Bool {
            range.contains(position(at: moment, latitude: latitude, longitude: longitude).elevation)
        }
        let step: TimeInterval = 60
        var start = date
        if inside(date) {
            // Schon mittendrin: den Beginn rückwärts suchen.
            var probe = date
            var steps = 0
            while steps < 600, inside(probe.addingTimeInterval(-step)) {
                probe = probe.addingTimeInterval(-step)
                steps += 1
            }
            start = probe
        } else {
            var found = false
            var probe = date
            for _ in 0..<(36 * 60) {
                probe = probe.addingTimeInterval(step)
                if inside(probe) {
                    start = probe
                    found = true
                    break
                }
            }
            guard found else { return nil }
        }
        var end = max(start, date)
        for _ in 0..<(24 * 60) {
            end = end.addingTimeInterval(step)
            if !inside(end) { break }
        }
        return SolarWindow(start: start, end: end)
    }

    /// Richtung der Sonne relativ zur Blickrichtung der Kamera: 0 = geradeaus, positiv = rechts, ±180 = im Rücken.
    static func relativeBearing(azimuth: Double, heading: Double) -> Double {
        var delta = (azimuth - heading).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }

    /// „N“, „NO“, „O“ … für eine Richtung in Grad.
    static func compassPoint(_ azimuth: Double) -> String {
        let points = ["N", "NO", "O", "SO", "S", "SW", "W", "NW"]
        let wrapped = (azimuth.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return points[Int((wrapped + 22.5) / 45) % 8]
    }

    /// „noch 0:24“ für ein laufendes Fenster, „in 2:14“ für ein kommendes.
    static func countdown(to window: SolarWindow, now: Date) -> String {
        let active = window.contains(now)
        let seconds = max(0, (active ? window.end : window.start).timeIntervalSince(now))
        let minutes = Int((seconds / 60).rounded(.up))
        return (active ? "noch " : "in ") + String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}
