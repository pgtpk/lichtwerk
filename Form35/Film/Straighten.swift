import Foundation

/// Findet die Schieflage eines Bilds an seinen Kanten: Horizont, Hauswände, Tischkanten.
/// Rechnet nur mit Helligkeiten und ist darum überall gleich und prüfbar.
enum Straighten {
    /// Größte Schieflage, die als Versehen gilt. Mehr ist vermutlich Absicht.
    static let limit = 12.0
    private static let binWidth = 0.25

    /// Schieflage in Grad, im Uhrzeigersinn; mit diesem Wert als Drehung des Ausschnitts steht das Bild gerade.
    /// `pixels` sind Helligkeiten 0…255, zeilenweise von oben. `nil`, wenn keine klare Richtung zu finden ist.
    static func tilt(pixels: [UInt8], width: Int, height: Int) -> Double? {
        guard width >= 16, height >= 16, pixels.count == width * height else { return nil }
        let count = Int(2 * limit / binWidth) + 1
        var bins = [Double](repeating: 0, count: count)
        var strong = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                func p(_ dx: Int, _ dy: Int) -> Double { Double(pixels[(y + dy) * width + x + dx]) }
                let gx = p(1, -1) + 2 * p(1, 0) + p(1, 1) - p(-1, -1) - 2 * p(-1, 0) - p(-1, 1)
                let gy = p(-1, 1) + 2 * p(0, 1) + p(1, 1) - p(-1, -1) - 2 * p(0, -1) - p(1, -1)
                let magnitude = (gx * gx + gy * gy).squareRoot()
                guard magnitude > 120 else { continue }
                // Abweichung der Kante von der nächsten Achse: Waagrechte und Senkrechte zählen gemeinsam.
                let angle = atan2(gy, gx) * 180 / .pi
                let deviation = angle - 90 * (angle / 90).rounded()
                guard abs(deviation) <= limit else { continue }
                bins[Int(((deviation + limit) / binWidth).rounded())] += magnitude
                strong += 1
            }
        }
        guard strong >= max(40, width * height / 400) else { return nil }
        // Glätten, dann die stärkste Richtung suchen.
        var smooth = bins
        for index in bins.indices {
            var sum = 0.0
            for offset in -2...2 where bins.indices.contains(index + offset) {
                sum += bins[index + offset] * (offset == 0 ? 3 : abs(offset) == 1 ? 2 : 1)
            }
            smooth[index] = sum / 9
        }
        guard let peak = smooth.indices.max(by: { smooth[$0] < smooth[$1] }) else { return nil }
        let mean = smooth.reduce(0, +) / Double(count)
        // Ohne deutliche Spitze gibt es keine Richtung, nach der sich ausrichten ließe.
        guard mean > 0, smooth[peak] >= 2.5 * mean else { return nil }
        var weight = 0.0
        var sum = 0.0
        for index in max(0, peak - 4)...min(count - 1, peak + 4) {
            weight += bins[index]
            sum += bins[index] * (Double(index) * binWidth - limit)
        }
        guard weight > 0 else { return nil }
        return sum / weight
    }
}
