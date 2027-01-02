import CoreGraphics
import Foundation

/// Gemaltes Licht: wo beim Vergrößern abgewedelt (heller) oder nachbelichtet (dunkler) wird.
/// Ein grobes Raster über dem Bild; die Übergänge sind weich, deshalb genügt die geringe Auflösung.
/// 128 heißt unverändert, darüber heller, darunter dunkler.
struct LightMask: Codable, Hashable, Sendable {
    static let width = 120
    static let height = 180
    /// So viele Blenden entspricht der volle Ausschlag der Maske.
    static let stops = 1.5

    private(set) var data: Data

    init() {
        data = Data(repeating: 128, count: Self.width * Self.height)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let stored = try container.decode(Data.self)
        // Eine Maske fremder Größe wird verworfen statt falsch gelesen.
        data = stored.count == Self.width * Self.height ? stored : Data(repeating: 128, count: Self.width * Self.height)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(data)
    }

    var isNeutral: Bool { data.allSatisfy { $0 == 128 } }

    /// Wert an einer Rasterstelle: −1 (dunkelst) bis +1 (hellst).
    func value(x: Int, y: Int) -> Double {
        guard x >= 0, y >= 0, x < Self.width, y < Self.height else { return 0 }
        return (Double(data[y * Self.width + x]) - 128) / 127
    }

    /// Ein Tupfer mit weichem Rand. `point` liegt im Bild (0…1), `radius` ist ein Anteil der Bildbreite,
    /// `amount` gibt Richtung und Stärke: positiv hellt auf, negativ dunkelt ab.
    mutating func paint(at point: CGPoint, radius: Double, amount: Double) {
        let r = max(radius * Double(Self.width), 0.75)
        let cx = Double(point.x) * Double(Self.width)
        let cy = Double(point.y) * Double(Self.height)
        let x0 = max(Int((cx - r).rounded(.down)), 0)
        let x1 = min(Int((cx + r).rounded(.up)), Self.width - 1)
        let y0 = max(Int((cy - r).rounded(.down)), 0)
        let y1 = min(Int((cy + r).rounded(.up)), Self.height - 1)
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 {
            for x in x0...x1 {
                let dx = Double(x) + 0.5 - cx
                let dy = Double(y) + 0.5 - cy
                let t = 1 - min((dx * dx + dy * dy).squareRoot() / r, 1)
                let falloff = t * t * (3 - 2 * t)
                let index = y * Self.width + x
                let next = Double(data[index]) + amount * falloff * 127
                data[index] = UInt8(min(max(next.rounded(), 1), 255))
            }
        }
    }

    /// Ein Strich: Tupfer in kurzen Abständen von `start` bis `end`.
    mutating func stroke(from start: CGPoint, to end: CGPoint, radius: Double, amount: Double) {
        let dx = Double(end.x - start.x)
        let dy = Double(end.y - start.y) * Double(Self.height) / Double(Self.width)
        let length = (dx * dx + dy * dy).squareRoot()
        let steps = max(Int((length / max(radius / 3, 0.002)).rounded(.up)), 1)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            paint(
                at: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t),
                radius: radius, amount: amount
            )
        }
    }
}
