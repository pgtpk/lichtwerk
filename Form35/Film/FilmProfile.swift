import Foundation

enum FilmType: String, Codable, Sendable {
    case bw, color
}

struct GrainProfile: Codable, Hashable, Sendable {
    var amplitude: Double
    /// Relative Korngröße; 1 entspricht etwa einem Film mit ISO 200 bis 400.
    var size: Double
    /// Wie stark das Korn in den Mitteltönen gegenüber Schatten und Lichtern hervortritt (0…1).
    var densityResponse: Double
    /// 1 = einfarbiges Korn, 0 = unabhängig je Farbkanal.
    var channelCorrelation: Double
}

struct HalationProfile: Codable, Hashable, Sendable {
    /// Radius als Anteil der Rahmenbreite.
    var radius: Double
    var intensity: Double
    var color: [Double]
}

/// Ein Filmprofil. Liegt als versionierte JSON-Ressource in `Resources/Profiles/films.json`.
struct FilmProfile: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var type: FilmType
    /// Nennempfindlichkeit des simulierten Films. Hat mit der Sensor-ISO nichts zu tun.
    var iso: Int
    var baseExposureOffset: Double
    /// Steilheit je Farbkanal.
    var contrast: [Double]
    /// Versatz je Farbkanal in log10-Belichtung; erzeugt Farbstiche über die ganze Kurve.
    var channelOffset: [Double]
    var toe: Double
    /// Knie der Schulter: darüber rollen die Lichter weich ab.
    var shoulder: Double
    var blackPoint: Double
    var whitePoint: Double
    /// 3 × 3, zeilenweise.
    var colorMatrix: [Double]
    var saturation: Double
    /// Gewichtung der Eingangskanäle für Schwarz-Weiß.
    var monoWeights: [Double]
    var shadowTint: [Double]
    var highlightTint: [Double]
    var grain: GrainProfile
    var halation: HalationProfile
    /// Kontrastzuwachs je Blendenstufe Push.
    var pushResponse: Double

    var isMonochrome: Bool { type == .bw }

    /// Neutrales Profil für den Fall, dass die Profildatei fehlt oder beschädigt ist.
    static let fallback = FilmProfile(
        id: "neutral", name: "NEUTRAL", type: .color, iso: 100, baseExposureOffset: 0,
        contrast: [1, 1, 1], channelOffset: [0, 0, 0], toe: 0, shoulder: 0.8, blackPoint: 0, whitePoint: 1,
        colorMatrix: [1, 0, 0, 0, 1, 0, 0, 0, 1], saturation: 1, monoWeights: [0.3, 0.5, 0.2],
        shadowTint: [0, 0, 0], highlightTint: [0, 0, 0],
        grain: GrainProfile(amplitude: 0, size: 1, densityResponse: 0.5, channelCorrelation: 1),
        halation: HalationProfile(radius: 0.015, intensity: 0, color: [1, 1, 1]),
        pushResponse: 0.1
    )
}

struct LensProfile: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var focalLength: Int
    var contrast: Double
    var microcontrast: Double
    var vignetting: Double
    var bloom: Double
    var distortion: Double
    var chromaticAberration: Double
    var edgeSoftness: Double
    var transmission: [Double]
    /// Kurze Beschreibung des Charakters. Die Brennweite wählt der Leuchtrahmen, nicht das Objektiv.
    var character: String? = nil
    /// Das Vorbild: welche Bauart und Zeit hinter dem Charakter steht.
    var origin: String? = nil
    /// Der Rand dreht sich um die Bildmitte, wie bei einem gewölbten Bildfeld. Winkel in der Ecke, im Bogenmaß.
    var swirl: Double? = nil
    /// Streulicht im Glas: hebt die Schatten um einen Anteil der mittleren Helligkeit des Bilds.
    var veil: Double? = nil
    /// Weite des Scheins um Lichter, bezogen auf den üblichen Radius. Klein heißt eng und kräftig, groß weich.
    var glowRadius: Double? = nil
    /// Form des Randabfalls: 0 fällt gleichmäßig zum Rand, 1 bleibt lange hell und bricht erst in den Ecken ein.
    var falloff: Double? = nil

    static let neutral = LensProfile(
        id: "neutral", name: "NEUTRAL", focalLength: 0, contrast: 1, microcontrast: 0, vignetting: 0,
        bloom: 0, distortion: 0, chromaticAberration: 0, edgeSoftness: 0, transmission: [1, 1, 1]
    )
}

extension LensProfile {
    /// Blendenreihe der virtuellen Blende.
    static let apertures: [Double] = [1.4, 2, 2.8, 4, 5.6, 8, 11, 16]
    /// Bei dieser Blende gilt das Profil so, wie es in der Datei steht.
    static let referenceAperture = 2.0

    /// Das Profil bei einer anderen Blende: Abgeblendet gehen Vignette, Überstrahlung, Randunschärfe und
    /// Farbsäume zurück und der Mikrokontrast steigt; ganz geschlossen nimmt die Beugung wieder Schärfe.
    /// Die Schärfentiefe ändert sich nicht: Die Blende des iPhones ist fest.
    func stopped(to aperture: Double?) -> LensProfile {
        guard let aperture, aperture > 0, id != LensProfile.neutral.id else { return self }
        let stops = 2 * log2(aperture / Self.referenceAperture)
        let character = min(max(1 - stops / 4, 0.05), 1.25)
        let sharpening = max(0, 1 - abs(stops - 3.5) / 3.5)
        let diffraction = max(0, stops - 5) * 0.08
        var lens = self
        lens.vignetting *= character
        lens.bloom *= character
        lens.edgeSoftness *= character
        lens.chromaticAberration *= character
        lens.swirl = (swirl ?? 0) * character
        // Streulicht bleibt zur Hälfte auch abgeblendet: Es sitzt im Glas, nicht in der Öffnung.
        lens.veil = (veil ?? 0) * (0.5 + 0.5 * min(character, 1))
        lens.microcontrast += 0.14 * sharpening - diffraction
        return lens
    }
}

/// Virtueller Farbfilter vor dem Objektiv. Wirkt nur bei Schwarz-Weiß-Film.
enum ColorFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case neutral, yellow, orange, red, green, blue

    var id: String { rawValue }

    var title: String {
        switch self {
        case .neutral: "Neutral"
        case .yellow: "Gelb"
        case .orange: "Orange"
        case .red: "Rot"
        case .green: "Grün"
        case .blue: "Blau"
        }
    }

    var weights: [Double] {
        switch self {
        case .neutral: [1, 1, 1]
        case .yellow: [1.1, 1.05, 0.55]
        case .orange: [1.3, 0.9, 0.35]
        case .red: [1.7, 0.45, 0.15]
        case .green: [0.6, 1.4, 0.5]
        case .blue: [0.4, 0.7, 1.8]
        }
    }
}

enum ProfileError: Error, Equatable {
    case missing(String)
    case unsupportedVersion(Int)
    case invalid(String)
}

private struct ProfileFile<Profile: Decodable>: Decodable {
    var schemaVersion: Int
    var profiles: [Profile]
}

/// Alle Film- und Objektivprofile der App.
struct ProfileLibrary: Sendable {
    static let supportedSchemaVersion = 1

    let films: [FilmProfile]
    let lenses: [LensProfile]
    /// Gesetzt, wenn die Profildateien nicht lesbar waren und Ersatzprofile gelten.
    let loadError: ProfileError?

    func film(_ id: String) -> FilmProfile {
        films.first { $0.id == id } ?? films.first ?? .fallback
    }

    func lens(_ id: String) -> LensProfile {
        lenses.first { $0.id == id } ?? .neutral
    }

    /// Lädt die Profile aus dem Bundle. Schlägt das fehl, arbeitet die App mit neutralen Ersatzprofilen weiter.
    static func load(bundle: Bundle = .main) -> ProfileLibrary {
        do {
            let films = try decodeFilms(data(named: "films", in: bundle))
            let lenses = try decodeLenses(data(named: "lenses", in: bundle))
            return ProfileLibrary(films: films, lenses: lenses, loadError: nil)
        } catch {
            return ProfileLibrary(films: [.fallback], lenses: [.neutral], loadError: (error as? ProfileError) ?? .invalid("unbekannt"))
        }
    }

    private static func data(named name: String, in bundle: Bundle) throws -> Data {
        guard let url = bundle.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else {
            throw ProfileError.missing(name)
        }
        return data
    }

    static func decodeFilms(_ data: Data) throws -> [FilmProfile] {
        let file: ProfileFile<FilmProfile> = try decode(data)
        for film in file.profiles {
            let triples = [film.contrast, film.channelOffset, film.monoWeights, film.shadowTint, film.highlightTint, film.halation.color]
            guard triples.allSatisfy({ $0.count == 3 }), film.colorMatrix.count == 9,
                  film.grain.size > 0, film.shoulder > 0, film.shoulder < 1
            else { throw ProfileError.invalid(film.id) }
        }
        guard !file.profiles.isEmpty else { throw ProfileError.invalid("films") }
        return file.profiles
    }

    static func decodeLenses(_ data: Data) throws -> [LensProfile] {
        let file: ProfileFile<LensProfile> = try decode(data)
        guard !file.profiles.isEmpty, file.profiles.allSatisfy({ $0.transmission.count == 3 }) else {
            throw ProfileError.invalid("lenses")
        }
        return file.profiles
    }

    private static func decode<Profile: Decodable>(_ data: Data) throws -> ProfileFile<Profile> {
        guard let file = try? JSONDecoder().decode(ProfileFile<Profile>.self, from: data) else {
            throw ProfileError.invalid("json")
        }
        guard file.schemaVersion == supportedSchemaVersion else {
            throw ProfileError.unsupportedVersion(file.schemaVersion)
        }
        return file
    }
}
