import Foundation

/// Normierter Ausschnitt im hochkant ausgerichteten Originalbild, Ursprung oben links.
struct CropRect: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

/// Metadaten einer Aufnahme. Liegt als JSON neben der unveränderten Originaldatei.
/// Reale Aufnahmewerte und simulierte Filmwerte stehen getrennt; das Original wird nie verändert.
struct ShotRecord: Codable, Hashable, Identifiable, Sendable {
    static let currentSchemaVersion = 2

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

    // Simulierte Filmwerte
    var rollID: UUID?
    var frameNumber = 0
    var filmID = "color400"
    var lensID = "neutral"
    /// Zufallswert für das Korn. Bleibt für die Lebensdauer der Aufnahme gleich.
    var seed: UInt32 = 0
    var settings = DevelopmentSettings.neutral
    var favorite = false
    /// Mit welcher Kamera aufgenommen wurde.
    var camera = CameraPosition.back
    /// Verbindet die beiden Bilder einer gleichzeitigen Aufnahme mit Rück- und Frontkamera.
    var pairID: UUID?
    /// Ort der Aufnahme. Nur gesetzt, wenn das Info-Icon „Ort“ beim Auslösen eingeschaltet war.
    var place: PlaceStamp?
    /// Ob die Originaldatei eine Tiefenkarte enthält. Nur dann lässt sich Schärfentiefe rechnen.
    var hasDepth = false
    /// Erkannte und von Hand vergebene Tags. `nil` heißt: noch nicht ausgewertet.
    var tags: [String]?
    /// Wann die Aufnahme als Favorit in die Fotos-App gesichert wurde. Danach wird sie nicht erneut gesichert.
    var savedToPhotos: Date?

    /// Auflösung des Ausschnitts in Megapixeln.
    var megapixels: Double {
        Double(pixelWidth) * Double(pixelHeight) * crop.width * crop.height / 1_000_000
    }

    /// Pixelgröße des Ausschnitts.
    var cropPixelSize: (width: Int, height: Int) {
        (Int((Double(pixelWidth) * crop.width).rounded()), Int((Double(pixelHeight) * crop.height).rounded()))
    }
}

extension ShotRecord {
    /// Liest auch Aufnahmen der ersten Entwicklungsstufe, denen die Filmwerte noch fehlen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        id = try c.decode(UUID.self, forKey: .id)
        capturedAt = try c.decode(Date.self, forKey: .capturedAt)
        originalFile = try c.decode(String.self, forKey: .originalFile)
        crop = try c.decode(CropRect.self, forKey: .crop)
        focalLength = try c.decode(Int.self, forKey: .focalLength)
        baseFocalLength = try c.decode(Double.self, forKey: .baseFocalLength)
        iso = try c.decodeIfPresent(Double.self, forKey: .iso)
        exposureTime = try c.decodeIfPresent(Double.self, forKey: .exposureTime)
        exposureBias = try c.decodeIfPresent(Double.self, forKey: .exposureBias) ?? 0
        pixelWidth = try c.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try c.decode(Int.self, forKey: .pixelHeight)
        rollID = try c.decodeIfPresent(UUID.self, forKey: .rollID)
        frameNumber = try c.decodeIfPresent(Int.self, forKey: .frameNumber) ?? 0
        filmID = try c.decodeIfPresent(String.self, forKey: .filmID) ?? "color400"
        lensID = try c.decodeIfPresent(String.self, forKey: .lensID) ?? "neutral"
        seed = try c.decodeIfPresent(UInt32.self, forKey: .seed) ?? UInt32(truncatingIfNeeded: id.hashValue)
        settings = try c.decodeIfPresent(DevelopmentSettings.self, forKey: .settings) ?? .neutral
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        camera = try c.decodeIfPresent(CameraPosition.self, forKey: .camera) ?? .back
        pairID = try c.decodeIfPresent(UUID.self, forKey: .pairID)
        place = try c.decodeIfPresent(PlaceStamp.self, forKey: .place)
        hasDepth = try c.decodeIfPresent(Bool.self, forKey: .hasDepth) ?? false
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
        savedToPhotos = try c.decodeIfPresent(Date.self, forKey: .savedToPhotos)
    }
}

enum RollMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case digital, analog, purist

    var id: String { rawValue }

    var title: String {
        switch self {
        case .digital: "Digital"
        case .analog: "Analog"
        case .purist: "Purist"
        }
    }
}

/// Eine Filmrolle. Die App führt eine fortlaufende Rolle; die Modi Analog und Purist
/// gibt es nicht mehr, sie bleiben nur lesbar, damit ältere Daten nicht verloren gehen.
struct Roll: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var number: Int
    var mode: RollMode
    var filmID: String?
    /// Nur im Modus Purist festgelegt.
    var lensID: String?
    /// `nil` bedeutet unbegrenzt.
    var length: Int?
    var createdAt: Date
    var developedAt: Date?

    var isDeveloped: Bool { mode == .digital || developedAt != nil }
}
