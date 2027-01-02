import XCTest
@testable import Form35

final class ArchiveSearchTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var now: Date { date(2027, 1, 2, hour: 12) }

    private func parse(_ text: String) -> DateSpan? {
        ArchiveSearch.parseDate(text, now: now, calendar: calendar)
    }

    func testSingleDays() {
        for text in ["31.12.2026", "31.12.26", "31. Dezember 2026", "31 dez 2026"] {
            let span = parse(text)
            XCTAssertEqual(span?.start, date(2026, 12, 31), text)
            XCTAssertEqual(span?.end, date(2027, 1, 1), text)
            XCTAssertEqual(span?.label, "31. Dez 2026", text)
        }
        XCTAssertEqual(parse("1.1.")?.start, date(2027, 1, 1), "Ohne Jahr gilt das laufende")
        XCTAssertEqual(parse("heute")?.start, date(2027, 1, 2))
        XCTAssertEqual(parse("Gestern")?.start, date(2027, 1, 1))
        XCTAssertNil(parse("31.2.2026"), "Diesen Tag gibt es nicht")
    }

    func testMonthsAndYears() {
        XCTAssertEqual(parse("Dezember 2026")?.start, date(2026, 12, 1))
        XCTAssertEqual(parse("Dezember 2026")?.end, date(2027, 1, 1))
        XCTAssertEqual(parse("Dezember 2026")?.label, "Dezember 2026")
        XCTAssertEqual(parse("12/2026")?.start, date(2026, 12, 1))
        XCTAssertEqual(parse("Dezember")?.start, date(2026, 12, 1), "Ohne Jahr der jüngste vergangene Dezember")
        XCTAssertEqual(parse("januar")?.start, date(2027, 1, 1))
        XCTAssertEqual(parse("2026")?.start, date(2026, 1, 1))
        XCTAssertEqual(parse("2026")?.end, date(2027, 1, 1))
    }

    func testRanges() {
        for text in ["Dezember 2026 bis Januar 2027", "dez 2026 - jan 2027", "12/2026–01/2027"] {
            let span = parse(text)
            XCTAssertEqual(span?.start, date(2026, 12, 1), text)
            XCTAssertEqual(span?.end, date(2027, 2, 1), text)
            XCTAssertEqual(span?.label, "Dez 2026 – Jan 2027", text)
        }
        let days = parse("24.12.2026 bis 31.12.2026")
        XCTAssertEqual(days?.start, date(2026, 12, 24))
        XCTAssertEqual(days?.end, date(2027, 1, 1), "Der letzte Tag gehört dazu")
        XCTAssertNil(parse("Januar 2027 bis Dezember 2026"), "Rückwärts ist kein Zeitraum")
    }

    func testWordsAndPlainNumbersAreNotDates() {
        for text in ["Urlaub", "50 mm", "50", "Hund 2026", "", "MONO 400"] {
            XCTAssertNil(parse(text), text)
        }
        XCTAssertEqual(ArchiveSearch.token(for: " Urlaub ", now: now, calendar: calendar), .tag("Urlaub"))
        XCTAssertEqual(ArchiveSearch.token(for: "Dezember 2026", now: now, calendar: calendar)?.isDate, true)
        XCTAssertNil(ArchiveSearch.token(for: "  ", now: now, calendar: calendar))
    }

    func testTokensCombine() throws {
        let profiles = ProfileLibrary.load()
        func shot(_ when: Date, tags: [String]) -> ShotRecord {
            var record = ShotRecord(
                id: UUID(), capturedAt: when, originalFile: "a.heic",
                crop: CropRect(x: 0, y: 0, width: 1, height: 1), focalLength: 50, baseFocalLength: 26,
                exposureBias: 0, pixelWidth: 4000, pixelHeight: 6000
            )
            record.tags = tags
            return record
        }
        let december = shot(date(2026, 12, 24, hour: 10), tags: ["Urlaub", "Hund"])
        let january = shot(date(2027, 1, 1, hour: 10), tags: ["Urlaub"])
        let span = try XCTUnwrap(parse("Dezember 2026"))
        func match(_ record: ShotRecord, _ tokens: [SearchToken], draft: String = "") -> Bool {
            ArchiveSearch.matches(record, tokens: tokens, draft: draft, profiles: profiles, now: now, calendar: calendar)
        }
        XCTAssertTrue(match(december, [.tag("Urlaub"), .span(span)]))
        XCTAssertFalse(match(january, [.tag("Urlaub"), .span(span)]), "Beide Bausteine müssen passen")
        XCTAssertTrue(match(december, [.tag("urlaub"), .tag("Hund")]))
        XCTAssertFalse(match(january, [.tag("Urlaub"), .tag("Hund")]))
        XCTAssertTrue(match(january, []), "Ohne Bausteine passt alles")
        // Die laufende Eingabe filtert schon, bevor sie gesetzt ist: als Datum oder als Teil eines Tags.
        XCTAssertTrue(match(january, [.tag("Urlaub")], draft: "1.1.2027"))
        XCTAssertFalse(match(december, [.tag("Urlaub")], draft: "1.1.2027"))
        XCTAssertTrue(match(december, [], draft: "hu"))

        let paged = ArchiveFilter.pager([december, january], favoritesOnly: false, keeping: nil, profiles: profiles, tokens: [.tag("Hund")])
        XCTAssertEqual(paged.map(\.id), [december.id])
    }

    func testAddingATokenTwiceKeepsOne() {
        let tokens = ArchiveSearch.adding(.tag("urlaub"), to: [.tag("Urlaub")])
        XCTAssertEqual(tokens.count, 1)
        XCTAssertEqual(ArchiveSearch.adding(.tag("Hund"), to: tokens).count, 2)
    }
}

@MainActor
final class AlbumTests: XCTestCase {
    private func makeLibrary() throws -> Library {
        let suite = "form35.album." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return Library(profiles: ProfileLibrary.load(), repository: nil, defaults: defaults)
    }

    func testAlbumsAreNamedOnceAndKeepTheirOrder() throws {
        let library = try makeLibrary()
        XCTAssertEqual(library.addAlbum("  Urlaub  2027 "), "Urlaub 2027")
        XCTAssertEqual(library.addAlbum("Familie"), "Familie")
        XCTAssertEqual(library.addAlbum("urlaub 2027"), "Urlaub 2027", "Derselbe Name legt kein zweites Album an")
        XCTAssertNil(library.addAlbum("   "))
        XCTAssertEqual(library.allAlbums, ["Urlaub 2027", "Familie"])
    }
}

final class CloudFilesTests: XCTestCase {
    func testWithoutICloudThereIsNoPreviewFolder() {
        let shot = ShotRecord(
            id: UUID(), capturedAt: Date(), originalFile: "a.heic",
            crop: CropRect(x: 0, y: 0, width: 1, height: 1), focalLength: 50, baseFocalLength: 26,
            exposureBias: 0, pixelWidth: 4000, pixelHeight: 6000
        )
        ThumbnailStore.usePreviewFolder(nil)
        XCTAssertNil(ThumbnailStore.previewURL(shot))
        XCTAssertFalse(ThumbnailStore.previewExists(shot))

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("form35-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            ThumbnailStore.usePreviewFolder(nil)
            try? FileManager.default.removeItem(at: folder)
        }
        ThumbnailStore.usePreviewFolder(folder)
        XCTAssertEqual(ThumbnailStore.previewURL(shot)?.lastPathComponent, ThumbnailStore.fileName(shot, size: ThumbnailStore.previewSize))
        XCTAssertFalse(ThumbnailStore.previewExists(shot))
        let context = CGContext(
            data: nil, width: 4, height: 6, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        if let image = context?.makeImage() {
            ThumbnailStore.writePreview(image, shot: shot)
            XCTAssertTrue(ThumbnailStore.previewExists(shot))
            var changed = shot
            changed.settings.exposure = 1
            XCTAssertFalse(ThumbnailStore.previewExists(changed), "Eine geänderte Entwicklung braucht eine neue Vorschau")
        } else {
            XCTFail("Kein Testbild")
        }
    }

    func testTheNewestOriginalsStayOnTheDevice() {
        let shots = (0..<10).map { index in
            ShotRecord(
                id: UUID(), capturedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 60), originalFile: "\(index).heic",
                crop: CropRect(x: 0, y: 0, width: 1, height: 1), focalLength: 50, baseFocalLength: 26,
                exposureBias: 0, pixelWidth: 4000, pixelHeight: 6000
            )
        }
        let candidates = CloudFiles.candidates(shots.shuffled(), keep: 4)
        XCTAssertEqual(candidates.map(\.originalFile), ["5.heic", "4.heic", "3.heic", "2.heic", "1.heic", "0.heic"])
        XCTAssertTrue(CloudFiles.candidates(shots, keep: 40).isEmpty)
    }

    func testLocalFilesCountAsLocalAndAreNeverOffloaded() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("form35-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.heic")
        try Data([1, 2, 3]).write(to: file)
        XCTAssertTrue(CloudFiles.isLocal(file))
        XCTAssertTrue(CloudFiles.exists(file))
        let present = await CloudFiles.fetch(file, timeout: 0.1)
        XCTAssertTrue(present)
        XCTAssertFalse(CloudFiles.offload(file), "Eine Datei außerhalb von iCloud bleibt, wo sie ist")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        let missing = folder.appendingPathComponent("b.heic")
        XCTAssertFalse(CloudFiles.isLocal(missing))
        XCTAssertFalse(CloudFiles.exists(missing))
        let absent = await CloudFiles.fetch(missing, timeout: 0.1)
        XCTAssertFalse(absent)

        // Eine Datei, die erst später erscheint, wird beim Warten bemerkt: Der Zustand wird jedes Mal frisch gelesen.
        XCTAssertFalse(CloudFiles.isLocal(missing))
        try Data([4]).write(to: missing)
        XCTAssertTrue(CloudFiles.isLocal(missing))
        XCTAssertEqual(CloudFiles.placeholder(for: missing).lastPathComponent, ".b.heic.icloud")
    }

    func testStorageOutsideICloudAdoptsNothing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("form35-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try FileStorage(root: root.appendingPathComponent("a"))
        let other = try FileStorage(root: root.appendingPathComponent("b"))
        XCTAssertFalse(local.isCloud)
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.previews.path), "Der Ordner für Vorschaubilder wird angelegt")
        let repository = FilePhotoRepository(storage: local)
        let moved = await repository.adopt(other)
        XCTAssertEqual(moved, 0)
        let offloaded = await repository.offload([])
        XCTAssertEqual(offloaded, 0)
    }
}
