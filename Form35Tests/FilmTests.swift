import XCTest
@testable import Form35

final class FilmProfileTests: XCTestCase {
    private let library = ProfileLibrary.load()

    func testBundledProfilesLoad() {
        XCTAssertNil(library.loadError)
        XCTAssertEqual(library.films.count, 12)
        XCTAssertEqual(library.lenses.count, 6)
        XCTAssertEqual(library.films.filter(\.isMonochrome).count, 6)
        XCTAssertEqual(Set(library.films.map(\.id)).count, 12)
        XCTAssertEqual(Set(library.lenses.map(\.id)).count, 6)
    }

    func testEveryFilmHasItsOwnCharacter() {
        // Kein Profil darf nur eine Kontrast- oder Sättigungsvariante eines anderen sein:
        // Kurve, Korn und Farbreaktion zusammen müssen sich paarweise unterscheiden.
        func signature(_ film: FilmProfile) -> [Double] {
            let curve = stride(from: -2.0, through: 1.0, by: 0.25).map {
                FilmMath.tone($0, contrast: film.contrast[1], toe: film.toe, shoulder: film.shoulder, black: film.blackPoint, white: film.whitePoint)
            }
            return curve + [film.grain.amplitude * 5, film.grain.size / 3] + film.monoWeights + film.colorMatrix.map { $0 / 2 }
        }
        let films = library.films
        for a in films.indices {
            for b in films.indices where b > a {
                let distance = zip(signature(films[a]), signature(films[b])).map { abs($0 - $1) }.max() ?? 0
                XCTAssertGreaterThan(distance, 0.02, "\(films[a].name) und \(films[b].name) sind sich zu ähnlich")
            }
        }
    }

    func testUnknownIdentifiersFallBack() {
        XCTAssertEqual(library.film("gibt-es-nicht").id, library.films[0].id)
        XCTAssertEqual(library.lens("gibt-es-nicht"), .neutral)
    }

    func testDamagedFileIsRejected() {
        XCTAssertThrowsError(try ProfileLibrary.decodeFilms(Data("kein json".utf8))) { error in
            XCTAssertEqual(error as? ProfileError, .invalid("json"))
        }
    }

    func testUnsupportedVersionIsRejected() {
        let data = Data(#"{"schemaVersion": 99, "profiles": []}"#.utf8)
        XCTAssertThrowsError(try ProfileLibrary.decodeFilms(data)) { error in
            XCTAssertEqual(error as? ProfileError, .unsupportedVersion(99))
        }
    }

    func testProfileWithWrongArrayLengthIsRejected() throws {
        var film = FilmProfile.fallback
        film.id = "kaputt"
        film.colorMatrix = [1, 0, 0]
        let object: [String: Any] = [
            "schemaVersion": 1,
            "profiles": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(film))]
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try ProfileLibrary.decodeFilms(data)) { error in
            XCTAssertEqual(error as? ProfileError, .invalid("kaputt"))
        }
    }
}

final class FilmMathTests: XCTestCase {
    private let library = ProfileLibrary.load()

    func testToneCurvesRiseMonotonically() {
        for film in library.films {
            var previous = -Double.infinity
            for step in 0...120 {
                let value = FilmMath.tone(-3 + Double(step) * 0.04, contrast: film.contrast[1], toe: film.toe, shoulder: film.shoulder, black: film.blackPoint, white: film.whitePoint)
                XCTAssertGreaterThanOrEqual(value, previous, film.name)
                previous = value
            }
        }
    }

    func testToneCurvesStayInRangeAndRollOff() {
        for film in library.films {
            let args = (film.contrast[1], film.toe, film.shoulder, film.blackPoint, film.whitePoint)
            let shadow = FilmMath.tone(-3, contrast: args.0, toe: args.1, shoulder: args.2, black: args.3, white: args.4)
            let high = FilmMath.tone(1.2, contrast: args.0, toe: args.1, shoulder: args.2, black: args.3, white: args.4)
            let higher = FilmMath.tone(1.6, contrast: args.0, toe: args.1, shoulder: args.2, black: args.3, white: args.4)
            XCTAssertGreaterThanOrEqual(shadow, 0, film.name)
            XCTAssertLessThan(shadow, 0.12, film.name)
            // Die Kurve darf knapp über 1 hinauslaufen; der Shader begrenzt die Ausgabe.
            XCTAssertLessThanOrEqual(higher, 1.07, film.name)
            // Weicher Auslauf: weit oben ändert sich kaum noch etwas.
            XCTAssertLessThan(higher - high, 0.05, film.name)
        }
    }

    func testNeutralMidGrey() {
        let value = FilmMath.tone(0, contrast: 1, toe: 0, shoulder: 0.8, black: 0, white: 1)
        XCTAssertEqual(value, 0.4663, accuracy: 0.001)
    }

    func testMonochromeWeightsAreNormalised() {
        for film in library.films where film.isMonochrome {
            for filter in ColorFilter.allCases {
                let w = FilmMath.monoWeights(film: film, filter: filter)
                XCTAssertEqual(w.x + w.y + w.z, 1, accuracy: 1e-5, "\(film.name) \(filter.rawValue)")
            }
        }
    }

    func testRedFilterDarkensBlue() {
        let film = library.film("mono400")
        let neutral = FilmMath.monoWeights(film: film, filter: .neutral)
        let red = FilmMath.monoWeights(film: film, filter: .red)
        XCTAssertGreaterThan(red.x, neutral.x)
        XCTAssertLessThan(red.z, neutral.z)
    }

    func testUniformLayoutMatchesShader() {
        XCTAssertEqual(MemoryLayout<RenderUniforms>.stride, 19 * 16)
        XCTAssertEqual(MemoryLayout<RenderUniforms>.alignment, 16)
    }

    func testPushRaisesExposureContrastAndGrain() {
        let film = library.film("mono400")
        let view = RenderView.still(outputSize: CGSize(width: 400, height: 600), sourceWidth: 400)
        var pushed = DevelopmentSettings.neutral
        pushed.push = 1
        let base = FilmMath.uniforms(film: film, lens: .neutral, settings: .neutral, seed: 1, view: view)
        let plus = FilmMath.uniforms(film: film, lens: .neutral, settings: pushed, seed: 1, view: view)
        XCTAssertEqual(plus.wbExp.w / base.wbExp.w, 2, accuracy: 1e-4)
        XCTAssertGreaterThan(plus.contrast.y, base.contrast.y)
        XCTAssertGreaterThan(plus.grain.x, base.grain.x)
    }

    func testSettingsAndSeedSurviveARoundTrip() throws {
        var settings = DevelopmentSettings.neutral
        settings.exposure = 0.35
        settings.filter = .orange
        settings.grain = 1.4
        let decoded = try JSONDecoder().decode(DevelopmentSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }

    func testAdjustmentsReadAndWriteEveryField() {
        for adjustment in Adjustment.allCases {
            var settings = DevelopmentSettings.neutral
            let target = adjustment.range.upperBound
            adjustment.set(target, in: &settings)
            XCTAssertEqual(adjustment.value(in: settings), target, adjustment.rawValue)
            XCTAssertNotEqual(settings, .neutral, adjustment.rawValue)
        }
    }
}
