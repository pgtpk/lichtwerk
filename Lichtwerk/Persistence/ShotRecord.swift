import Foundation

/// Normierter Ausschnitt im hochkant ausgerichteten Originalbild, Ursprung oben links.
struct CropRect: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

/// Metadaten einer Aufnahme. Liegt als JSON neben der unveränderten Originaldatei.
/// Der Ausschnitt wird nur beschrieben, nie in das Original geschrieben.
struct ShotRecord: Codable, Equatable, Identifiable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = ShotRecord.currentSchemaVersion
    var id: UUID
    var capturedAt: Date
    var originalFile: String

    // Reale Aufnahmewerte
    var crop: CropRect
    var focalLength: Int
    var baseFocalLength: Double
    var iso: Double?
    var exposureTime: Double?
    var exposureBias: Double
    /// Abmessungen des Originals im Hochformat.
    var pixelWidth: Int
    var pixelHeight: Int

    /// Auflösung des Ausschnitts in Megapixeln.
    var megapixels: Double {
        Double(pixelWidth) * Double(pixelHeight) * crop.width * crop.height / 1_000_000
    }
}
