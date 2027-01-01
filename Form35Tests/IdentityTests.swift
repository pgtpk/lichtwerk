import XCTest
@testable import Form35

final class LensNamingTests: XCTestCase {
    /// Die Brennweite wählt der Leuchtrahmen. Ein Objektiv trägt deshalb keine Zahl im Namen und beschreibt seinen Charakter.
    func testLensesAreNamedByCharacterNotFocalLength() {
        let lenses = ProfileLibrary.load().lenses
        XCTAssertEqual(lenses.count, 7)
        for lens in lenses {
            XCTAssertNil(lens.name.rangeOfCharacter(from: .decimalDigits), lens.name)
            XCTAssertFalse((lens.character ?? "").isEmpty, lens.name)
        }
        XCTAssertEqual(Set(lenses.map(\.name)).count, lenses.count)
    }

    func testOlderShotsStillFindTheirLens() {
        let profiles = ProfileLibrary.load()
        for id in ["classic50", "luminous50", "reportage35", "vintage50", "portrait90", "swirl58", "neutral"] {
            XCTAssertEqual(profiles.lens(id).id, id)
        }
    }
}

final class LensCharacterTests: XCTestCase {
    private let profiles = ProfileLibrary.load()
    private let view = RenderView.still(outputSize: CGSize(width: 400, height: 600), sourceWidth: 400)

    private func uniforms(_ id: String, aperture: Double? = nil) -> RenderUniforms {
        FilmMath.uniforms(
            film: profiles.film("mono400"), lens: profiles.lens(id),
            settings: DevelopmentSettings(aperture: aperture), seed: 1, view: view
        )
    }

    /// Jedes Objektiv hat ein Merkmal, in dem es alle anderen übertrifft.
    func testEachLensLeadsInItsOwnTrait() {
        let ids = ["classic50", "luminous50", "reportage35", "vintage50", "portrait90", "swirl58"]
        func leader(_ value: (RenderUniforms) -> Float) -> String {
            ids.max { value(uniforms($0)) < value(uniforms($1)) } ?? ""
        }
        XCTAssertEqual(leader { $0.misc.y }, "luminous50", "stärkster Schein um Lichter")
        XCTAssertEqual(leader { $0.misc.z }, "reportage35", "höchster Mikrokontrast")
        XCTAssertEqual(leader { $0.lens2.y }, "vintage50", "meistes Streulicht")
        XCTAssertEqual(leader { $0.lens2.z }, "portrait90", "weitester Schein")
        XCTAssertEqual(leader { $0.lens2.x }, "swirl58", "stärkster Wirbel")
        XCTAssertEqual(leader { -$0.lens.x }, "reportage35", "tonnenförmige Verzeichnung")
    }

    func testNeutralLensAddsNothing() {
        let neutral = uniforms("neutral")
        XCTAssertEqual(neutral.lens, SIMD4<Float>(0, 0, 0, 0))
        XCTAssertEqual(neutral.lens2, SIMD4<Float>(0, 0, 1, 0))
    }

    func testStoppingDownCalmsTheSwirlButLeavesSomeVeil() {
        let open = uniforms("swirl58", aperture: 2)
        let closed = uniforms("swirl58", aperture: 11)
        XCTAssertLessThan(closed.lens2.x, open.lens2.x * 0.2)
        let veilOpen = uniforms("vintage50", aperture: 2).lens2.y
        let veilClosed = uniforms("vintage50", aperture: 11).lens2.y
        XCTAssertLessThan(veilClosed, veilOpen)
        XCTAssertGreaterThan(veilClosed, veilOpen * 0.45)
    }

    func testEveryLensNamesItsModel() {
        for lens in profiles.lenses {
            XCTAssertFalse((lens.origin ?? "").isEmpty, lens.name)
        }
    }
}

final class ArchivePagerTests: XCTestCase {
    private func shot(favorite: Bool) -> ShotRecord {
        var shot = ShotRecord(
            id: UUID(), capturedAt: Date(timeIntervalSince1970: 1_800_000_000), originalFile: "a.heic",
            crop: CropRect(x: 0, y: 0, width: 1, height: 1), focalLength: 50, baseFocalLength: 26,
            exposureBias: 0, pixelWidth: 4000, pixelHeight: 6000
        )
        shot.favorite = favorite
        return shot
    }

    func testWithoutFilterEverythingCanBePaged() {
        let shots = [shot(favorite: false), shot(favorite: true), shot(favorite: false)]
        XCTAssertEqual(ArchiveFilter.pager(shots, favoritesOnly: false, keeping: nil).map(\.id), shots.map(\.id))
    }

    func testFavoritesFilterPagesOnlyFavorites() {
        let shots = [shot(favorite: true), shot(favorite: false), shot(favorite: true), shot(favorite: false)]
        let paged = ArchiveFilter.pager(shots, favoritesOnly: true, keeping: shots[2].id)
        XCTAssertEqual(paged.map(\.id), [shots[0].id, shots[2].id])
    }

    func testShownShotStaysWhenItsHeartIsRemoved() {
        let shots = [shot(favorite: true), shot(favorite: false), shot(favorite: true)]
        let paged = ArchiveFilter.pager(shots, favoritesOnly: true, keeping: shots[1].id)
        XCTAssertEqual(paged.map(\.id), shots.map(\.id))
    }

    func testNoFavoritesShowsEverything() {
        let shots = [shot(favorite: false), shot(favorite: false)]
        XCTAssertEqual(ArchiveFilter.pager(shots, favoritesOnly: true, keeping: nil).count, 2)
    }
}

final class GazeTests: XCTestCase {
    /// Ein Auge als Raute zwischen x = 0,2 und 0,4; die Pupille liegt bei `pupil`.
    private func sample(yaw: Double = 0, pitch: Double = 0, pupil: Double? = 0.5) -> GazeSample {
        func eye(_ origin: Double) -> [CGPoint] {
            [CGPoint(x: origin, y: 0.5), CGPoint(x: origin + 0.1, y: 0.53), CGPoint(x: origin + 0.2, y: 0.5), CGPoint(x: origin + 0.1, y: 0.47)]
        }
        func point(_ origin: Double) -> CGPoint? { pupil.map { CGPoint(x: origin + 0.2 * $0, y: 0.5) } }
        return GazeSample(yaw: yaw, pitch: pitch, leftEye: eye(0.2), leftPupil: point(0.2), rightEye: eye(0.6), rightPupil: point(0.6))
    }

    func testCentredPupilsAndFrontalHeadMeanContact() {
        XCTAssertEqual(GazeEstimator.state(for: sample()), .contact)
        XCTAssertEqual(GazeEstimator.state(for: sample(pupil: 0.6)), .contact)
    }

    func testLookingAsideIsAway() {
        XCTAssertEqual(GazeEstimator.state(for: sample(pupil: 0.85)), .away)
        XCTAssertEqual(GazeEstimator.state(for: sample(pupil: 0.1)), .away)
    }

    func testTurnedOrTiltedHeadIsAway() {
        XCTAssertEqual(GazeEstimator.state(for: sample(yaw: 0.4)), .away)
        XCTAssertEqual(GazeEstimator.state(for: sample(pitch: -0.4)), .away)
    }

    func testNoFaceAndMissingPupils() {
        XCTAssertEqual(GazeEstimator.state(for: nil), .noFace)
        XCTAssertEqual(GazeEstimator.state(for: sample(pupil: nil)), .away)
    }

    func testPupilOffset() throws {
        let eye = [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.3, y: 0.52), CGPoint(x: 0.4, y: 0.5)]
        XCTAssertEqual(try XCTUnwrap(GazeEstimator.pupilOffset(eye: eye, pupil: CGPoint(x: 0.3, y: 0.5))), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(GazeEstimator.pupilOffset(eye: eye, pupil: CGPoint(x: 0.4, y: 0.5))), 0.5, accuracy: 0.001)
        XCTAssertNil(GazeEstimator.pupilOffset(eye: [], pupil: CGPoint(x: 0.3, y: 0.5)))
    }

    func testFilterNeedsThreeSamplesForContactAndTwoToLeave() {
        var filter = GazeFilter()
        XCTAssertEqual(filter.update(.contact), .noFace)
        XCTAssertEqual(filter.update(.contact), .noFace)
        XCTAssertEqual(filter.update(.contact), .contact)
        // Ein einzelner Ausreißer ändert nichts.
        XCTAssertEqual(filter.update(.away), .contact)
        XCTAssertEqual(filter.update(.contact), .contact)
        XCTAssertEqual(filter.update(.away), .contact)
        XCTAssertEqual(filter.update(.away), .away)
    }
}

final class VisionVocabularyTests: XCTestCase {
    /// Jeder übersetzte oder ausgeschlossene Begriff muss einer sein, den die Bilderkennung wirklich liefert.
    func testTranslatedTermsExistInTheClassifier() throws {
        let known = Set(Tagger.knownIdentifiers())
        try XCTSkipIf(known.isEmpty, "Die Bilderkennung meldet hier keine Begriffe.")
        XCTAssertEqual(Set(ShotTags.names.keys).subtracting(known), [])
        XCTAssertEqual(ShotTags.ignored.subtracting(known), [])
        XCTAssertGreaterThan(known.count, 1000)
    }

    func testTranslationsAreShortAndUsable() {
        for (identifier, name) in ShotTags.names {
            XCTAssertFalse(name.isEmpty, identifier)
            XCTAssertLessThanOrEqual(name.count, ShotTags.maximumLength, identifier)
        }
        XCTAssertEqual(ShotTags.label(for: "sunset_sunrise"), "Sonnenuntergang")
        XCTAssertEqual(ShotTags.label(for: "poodle"), "Hund")
    }
}
