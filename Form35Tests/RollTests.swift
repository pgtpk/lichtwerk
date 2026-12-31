import ImageIO
import XCTest
@testable import Form35

private func makeShot(roll: UUID? = nil, frame: Int = 1, film: String = "mono400", date: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> ShotRecord {
    let id = UUID()
    return ShotRecord(
        id: id, capturedAt: date, originalFile: id.uuidString + ".heic",
        crop: CropRect(x: 0.27, y: 0.24, width: 0.46, height: 0.52),
        focalLength: 50, baseFocalLength: 26, iso: 400, exposureTime: 1.0 / 125, exposureBias: 0,
        pixelWidth: 6048, pixelHeight: 8064,
        rollID: roll, frameNumber: frame, filmID: film, lensID: "classic50", seed: 4711
    )
}

final class RollLogicTests: XCTestCase {
    func testCounterAndFullness() {
        let analog = Roll(number: 2, mode: .analog, filmID: "mono400", length: 12, createdAt: Date())
        XCTAssertEqual(RollLogic.counterText(analog, exposed: 7), "07 / 12")
        XCTAssertFalse(RollLogic.isFull(analog, exposed: 11))
        XCTAssertTrue(RollLogic.isFull(analog, exposed: 12))
        XCTAssertEqual(RollLogic.nextFrameNumber(exposed: 7), 8)

        let digital = Roll(number: 1, mode: .digital, createdAt: Date())
        XCTAssertFalse(RollLogic.isFull(digital, exposed: 10_000))
        XCTAssertEqual(RollLogic.counterText(nil, exposed: 12), "012")
        XCTAssertTrue(digital.isDeveloped)
        XCTAssertFalse(analog.isDeveloped)
    }

    func testLocksOfAnalogAndPurist() {
        let analog = Roll(number: 2, mode: .analog, filmID: "mono400", length: 36, createdAt: Date())
        let purist = Roll(number: 3, mode: .purist, filmID: "mono400", lensID: "classic50", length: 36, createdAt: Date())
        XCTAssertTrue(RollLogic.canChangeFilm(active: nil))
        XCTAssertFalse(RollLogic.canChangeFilm(active: analog))
        XCTAssertTrue(RollLogic.canChangeLens(active: analog))
        XCTAssertFalse(RollLogic.canChangeLens(active: purist))
        XCTAssertTrue(RollLogic.canReview(active: analog))
        XCTAssertFalse(RollLogic.canReview(active: purist))
    }
}

final class RecordCompatibilityTests: XCTestCase {
    func testRecordOfTheFirstStageStillLoads() throws {
        let json = """
        {"schemaVersion":1,"id":"5F0E0B5E-3B7C-4E0E-9C39-0B1B6C0F0A11","capturedAt":"2026-12-31T15:00:00Z",
         "originalFile":"a.heic","crop":{"x":0.27,"y":0.24,"width":0.46,"height":0.52},"focalLength":50,
         "baseFocalLength":26,"iso":400,"exposureTime":0.008,"exposureBias":0,"pixelWidth":6048,"pixelHeight":8064}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(ShotRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.focalLength, 50)
        XCTAssertNil(record.rollID)
        XCTAssertEqual(record.settings, .neutral)
        XCTAssertEqual(record.filmID, "color400")
        XCTAssertFalse(record.favorite)
    }

    func testFilmValuesSurviveARoundTrip() throws {
        var shot = makeShot(roll: UUID(), frame: 9)
        shot.settings.grade = 0.8
        shot.settings.filter = .red
        shot.favorite = true
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(ShotRecord.self, from: encoder.encode(shot)), shot)
    }
}

@MainActor
final class LibraryTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("form35-library-" + UUID().uuidString, isDirectory: true)
        suite = "form35.tests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeLibrary() throws -> (Library, FilePhotoRepository) {
        let repository = FilePhotoRepository(storage: try FileStorage(root: root))
        return (Library(profiles: ProfileLibrary.load(), repository: repository, defaults: defaults), repository)
    }

    func testAnalogRollLocksFilmCountsFramesAndDevelops() async throws {
        let (library, repository) = try makeLibrary()
        await library.load()
        library.selectFilm("mono100")
        library.pendingMode = .analog
        library.pendingLength = 12
        await library.loadFilm()

        let roll = try XCTUnwrap(library.activeRoll)
        XCTAssertEqual(library.film.id, "mono100")
        library.selectFilm("gold200")
        XCTAssertEqual(library.film.id, "mono100", "Der eingelegte Film bleibt fest")

        for expected in 1...12 {
            let pending = await library.nextFrame()
            let slot = try XCTUnwrap(pending)
            XCTAssertEqual(slot.number, expected)
            let shot = makeShot(roll: slot.roll.id, frame: slot.number, film: "mono100")
            try await repository.save(original: Data([1]), record: shot)
            library.add(shot)
        }
        let full = await library.nextFrame()
        XCTAssertNil(full, "Eine volle Rolle nimmt keine Aufnahme mehr an")
        XCTAssertTrue(library.developedShots.isEmpty, "Vor der Entwicklung ist nichts zu sehen")

        await library.develop(roll)
        XCTAssertNil(library.activeRoll)
        XCTAssertEqual(library.developedShots.count, 12)
    }

    func testUnfinishedRollSurvivesARestart() async throws {
        let (first, repository) = try makeLibrary()
        await first.load()
        first.pendingMode = .purist
        first.pendingLength = 24
        await first.loadFilm()
        let pending = await first.nextFrame()
        let slot = try XCTUnwrap(pending)
        let shot = makeShot(roll: slot.roll.id, frame: slot.number)
        try await repository.save(original: Data([1]), record: shot)
        first.add(shot)

        // Neustart: neue Bibliothek über denselben Dateien.
        let (second, _) = try makeLibrary()
        await second.load()
        let roll = try XCTUnwrap(second.activeRoll)
        XCTAssertEqual(roll.mode, .purist)
        XCTAssertEqual(second.exposedCount(roll), 1)
        XCTAssertEqual(second.counterText, "01 / 24")
        let following = await second.nextFrame()
        let next = try XCTUnwrap(following)
        XCTAssertEqual(next.number, 2)
    }

    func testEditingChangesOnlyTheRecordNeverTheOriginal() async throws {
        let (library, repository) = try makeLibrary()
        await library.load()
        let pending = await library.nextFrame()
        let slot = try XCTUnwrap(pending)
        var shot = makeShot(roll: slot.roll.id, frame: slot.number)
        let original = Data((0..<2048).map { UInt8($0 % 251) })
        try await repository.save(original: original, record: shot)
        library.add(shot)

        shot.settings.exposure = 0.7
        shot.settings.grain = 1.6
        await library.update(shot)
        let count = await library.apply(shot.settings, toRollOf: shot)
        XCTAssertEqual(count, 1)

        XCTAssertEqual(try Data(contentsOf: repository.originalURL(for: shot)), original)
        let reloaded = await repository.loadAll()
        XCTAssertEqual(reloaded.first?.settings.exposure, 0.7)
        XCTAssertEqual(reloaded.first?.seed, 4711, "Der Korn-Seed bleibt erhalten")
    }

    func testOrphanedShotsOfTheFirstStageJoinTheDigitalRoll() async throws {
        let (_, repository) = try makeLibrary()
        try await repository.save(original: Data([1]), record: makeShot(roll: nil, frame: 0))
        let (library, _) = try makeLibrary()
        await library.load()
        XCTAssertEqual(library.developedShots.count, 1)
        XCTAssertEqual(library.developedShots.first?.frameNumber, 1)
        XCTAssertNotNil(library.developedShots.first?.rollID)
    }

    func testRecipesPersist() async throws {
        let (library, _) = try makeLibrary()
        await library.load()
        var settings = DevelopmentSettings.neutral
        settings.push = 1
        await library.saveRecipe(name: "  Kräftig ", settings: settings)
        let (second, _) = try makeLibrary()
        await second.load()
        XCTAssertEqual(second.recipes.map(\.name), ["Kräftig"])
        XCTAssertEqual(second.recipes.first?.settings.push, 1)
    }
}

final class ExportTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 40, height: 60, bitsPerComponent: 8, bytesPerRow: 160,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.4, green: 0.4, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
        return try XCTUnwrap(context.makeImage())
    }

    func testExportKeepsRealValuesAndMarksSimulatedOnes() throws {
        let profiles = ProfileLibrary.load()
        var shot = makeShot(frame: 7)
        shot.settings.filter = .orange
        let film = profiles.film("mono400")
        let metadata = Exporter.metadata(shot: shot, film: film, lens: profiles.lens("classic50"))
        let data = try Exporter.data(image: try image(), format: .jpeg, metadata: metadata)

        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertEqual((exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first, 400, "Reale Sensor-ISO, nicht der Nennwert des Films")
        XCTAssertEqual(exif[kCGImagePropertyExifExposureTime] as? Double ?? 0, 1.0 / 125, accuracy: 1e-6)
        XCTAssertEqual(exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int, 50)
        let comment = try XCTUnwrap(exif[kCGImagePropertyExifUserComment] as? String)
        XCTAssertTrue(comment.contains("Simulation"))
        XCTAssertTrue(comment.contains("MONO 400"))
        XCTAssertTrue(comment.contains("Orange"))
        XCTAssertTrue(comment.contains("4711"))
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary], "Ortsdaten erfasst die App nicht")
    }

    func testFileNames() {
        let roll = Roll(number: 3, mode: .analog, filmID: "mono400", length: 36, createdAt: Date())
        XCTAssertEqual(Exporter.fileName(shot: makeShot(frame: 7), roll: roll, format: .heif), "form35-r003-07.heic")
        XCTAssertEqual(Exporter.fileName(shot: makeShot(frame: 12), roll: roll, format: .jpeg), "form35-r003-12.jpg")
    }

    func testContactSheetHasContent() throws {
        let frames = try (1...8).map { ContactSheetRenderer.Frame(number: $0, image: try image(), favorite: $0 == 3, caption: "MONO 400") }
        XCTAssertGreaterThan(ContactSheetRenderer.jpeg(title: "Form 35", frames: frames).count, 2000)
        let pdf = ContactSheetRenderer.pdf(title: "Form 35", frames: frames)
        XCTAssertEqual(String(decoding: pdf.prefix(4), as: UTF8.self), "%PDF")
        XCTAssertEqual(ContactSheetRenderer.size(frameCount: 8).height, ContactSheetRenderer.size(frameCount: 12).height)
        XCTAssertGreaterThan(ContactSheetRenderer.size(frameCount: 13).height, ContactSheetRenderer.size(frameCount: 12).height)
    }

    func testArchiveSearch() {
        let shots = [makeShot(frame: 1, film: "mono400"), makeShot(frame: 2, film: "gold200")]
        let profiles = ProfileLibrary.load()
        func search(_ query: String, favorites: Bool = false) -> [Int] {
            ArchiveFilter.apply(shots, query: query, favoritesOnly: favorites, rollNumber: 4,
                                filmName: { profiles.film($0).name }, lensName: { profiles.lens($0).name }).map(\.frameNumber)
        }
        XCTAssertEqual(search(""), [1, 2])
        XCTAssertEqual(search("gold"), [2])
        XCTAssertEqual(search("50 mm"), [1, 2])
        XCTAssertEqual(search("rolle 4"), [1, 2])
        XCTAssertEqual(search("", favorites: true), [])
    }
}
