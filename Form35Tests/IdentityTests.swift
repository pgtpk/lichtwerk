import XCTest
@testable import Form35

final class LensNamingTests: XCTestCase {
    /// Die Brennweite wählt der Leuchtrahmen. Ein Objektiv trägt deshalb keine Zahl im Namen und beschreibt seinen Charakter.
    func testLensesAreNamedByCharacterNotFocalLength() {
        let lenses = ProfileLibrary.load().lenses
        XCTAssertEqual(lenses.count, 6)
        for lens in lenses {
            XCTAssertNil(lens.name.rangeOfCharacter(from: .decimalDigits), lens.name)
            XCTAssertFalse((lens.character ?? "").isEmpty, lens.name)
        }
        XCTAssertEqual(Set(lenses.map(\.name)).count, lenses.count)
    }

    func testOlderShotsStillFindTheirLens() {
        let profiles = ProfileLibrary.load()
        for id in ["classic50", "luminous50", "reportage35", "vintage50", "portrait90", "neutral"] {
            XCTAssertEqual(profiles.lens(id).id, id)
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
