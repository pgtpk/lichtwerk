import XCTest
@testable import Lichtwerk

final class PhotoRepositoryTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lichtwerk-tests-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func record(_ date: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> ShotRecord {
        let id = UUID()
        return ShotRecord(
            id: id,
            capturedAt: date,
            originalFile: id.uuidString + ".heic",
            crop: CropRect(x: 0.27, y: 0.24, width: 0.46, height: 0.52),
            focalLength: 50,
            baseFocalLength: 26,
            iso: 400,
            exposureTime: 1.0 / 125,
            exposureBias: 0,
            pixelWidth: 6048,
            pixelHeight: 8064
        )
    }

    func testSaveAndLoadKeepsOriginalBytesAndMetadata() async throws {
        let storage = try FileStorage(root: root)
        let repository = FilePhotoRepository(storage: storage)
        let shot = record()
        let bytes = Data((0..<4096).map { UInt8($0 % 251) })

        try await repository.save(original: bytes, record: shot)

        let loaded = await repository.loadAll()
        XCTAssertEqual(loaded, [shot])
        XCTAssertEqual(try Data(contentsOf: repository.originalURL(for: shot)), bytes)
    }

    func testLoadReturnsOldestFirst() async throws {
        let repository = FilePhotoRepository(storage: try FileStorage(root: root))
        let late = record(Date(timeIntervalSince1970: 1_800_000_500))
        let early = record(Date(timeIntervalSince1970: 1_800_000_100))
        try await repository.save(original: Data([1]), record: late)
        try await repository.save(original: Data([2]), record: early)

        let loaded = await repository.loadAll()
        XCTAssertEqual(loaded.map(\.id), [early.id, late.id])
    }

    func testDamagedRecordIsSkippedAndOthersSurvive() async throws {
        let storage = try FileStorage(root: root)
        let repository = FilePhotoRepository(storage: storage)
        let shot = record()
        try await repository.save(original: Data([1, 2, 3]), record: shot)
        try Data("kein json".utf8).write(to: storage.records.appendingPathComponent("defekt.json"))

        let loaded = await repository.loadAll()
        XCTAssertEqual(loaded, [shot])
    }

    func testRecordWithoutOriginalIsNotListed() async throws {
        let storage = try FileStorage(root: root)
        let repository = FilePhotoRepository(storage: storage)
        let shot = record()
        try await repository.save(original: Data([1]), record: shot)
        try FileManager.default.removeItem(at: repository.originalURL(for: shot))

        let loaded = await repository.loadAll()
        XCTAssertTrue(loaded.isEmpty)
    }

    func testMegapixelsOfCrop() {
        XCTAssertEqual(record().megapixels, 6048.0 * 8064.0 * 0.46 * 0.52 / 1_000_000, accuracy: 1e-6)
    }
}
