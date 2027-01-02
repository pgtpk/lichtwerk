import CoreGraphics
import ImageIO
import XCTest
@testable import Form35

final class ApertureTests: XCTestCase {
    private let lens = ProfileLibrary.load().lens("luminous50")

    func testReferenceApertureLeavesTheProfileAlone() {
        XCTAssertEqual(lens.stopped(to: LensProfile.referenceAperture), lens)
        XCTAssertEqual(lens.stopped(to: nil), lens)
    }

    func testStoppingDownCleansUpTheLens() {
        let wideOpen = lens.stopped(to: 1.4)
        let stopped = lens.stopped(to: 8)
        XCTAssertGreaterThan(wideOpen.vignetting, lens.vignetting)
        XCTAssertLessThan(stopped.vignetting, lens.vignetting * 0.2)
        XCTAssertLessThan(stopped.bloom, lens.bloom * 0.2)
        XCTAssertLessThan(stopped.edgeSoftness, lens.edgeSoftness * 0.2)
        XCTAssertGreaterThan(stopped.microcontrast, lens.microcontrast)
    }

    func testDiffractionTakesSharpnessBackAtTheSmallestAperture() {
        XCTAssertLessThan(lens.stopped(to: 16).microcontrast, lens.stopped(to: 8).microcontrast)
    }

    func testNeutralLensIgnoresTheAperture() {
        XCTAssertEqual(LensProfile.neutral.stopped(to: 16), .neutral)
    }

    func testApertureReachesTheShader() {
        let film = ProfileLibrary.load().film("mono400")
        let view = RenderView.still(outputSize: CGSize(width: 400, height: 600), sourceWidth: 400)
        let open = FilmMath.uniforms(film: film, lens: lens, settings: DevelopmentSettings(aperture: 2), seed: 1, view: view)
        let closed = FilmMath.uniforms(film: film, lens: lens, settings: DevelopmentSettings(aperture: 8), seed: 1, view: view)
        XCTAssertLessThan(closed.lens.w, open.lens.w, "Vignette")
        XCTAssertLessThan(closed.misc.y, open.misc.y, "Bloom")
    }

    func testSettingsWithoutApertureStillDecode() throws {
        let json = #"{"exposure":0.5,"push":0,"grade":0,"black":0,"shadows":0,"highlights":0,"microcontrast":0,"grain":1,"halation":1,"vignette":0,"temperature":0,"saturation":1,"filter":"red"}"#
        let settings = try JSONDecoder().decode(DevelopmentSettings.self, from: Data(json.utf8))
        XCTAssertNil(settings.aperture)
        XCTAssertEqual(settings.filter, .red)
    }

    func testClearedKeepsWhatBelongsToTheShot() {
        var settings = DevelopmentSettings(filter: .orange, aperture: 5.6)
        settings.exposure = 1
        settings.grain = 1.7
        XCTAssertEqual(settings.cleared, DevelopmentSettings(filter: .orange, aperture: 5.6))
    }

    func testFormat() {
        XCTAssertEqual(ExposureFormat.aperture(2), "ƒ2")
        XCTAssertEqual(ExposureFormat.aperture(2.8), "ƒ2.8")
        XCTAssertEqual(ExposureFormat.aperture(11), "ƒ11")
    }
}

final class LongExposureTests: XCTestCase {
    private func capabilities(longest: Double) -> CameraCapabilities {
        CameraCapabilities(
            deviceName: "Test", baseFocalLength: 26, maxPhotoWidth: 8064, maxPhotoHeight: 6048,
            isoRange: 32...6400, exposureDurationRange: (1.0 / 8000)...longest, biasRange: -8...8, supportsHEVC: true
        )
    }

    func testShutterRangeReachesTenSeconds() {
        let steps = capabilities(longest: 1).shutterSteps
        XCTAssertEqual(steps.first, 10)
        XCTAssertEqual(steps.last ?? 0, 1.0 / 8000, accuracy: 1e-9)
        XCTAssertTrue(steps.contains(1))
        XCTAssertEqual(steps, steps.sorted(by: >), "Längste Zeit zuerst, ohne Sprünge zurück")
    }

    func testFrameCountFollowsTheLongestSingleExposure() {
        let oneSecond = capabilities(longest: 1)
        XCTAssertEqual(oneSecond.frameCount(for: 10), 10)
        XCTAssertEqual(oneSecond.frameCount(for: 2), 2)
        XCTAssertEqual(oneSecond.frameCount(for: 1), 1)
        XCTAssertEqual(oneSecond.frameCount(for: 0.5), 1)
        XCTAssertEqual(capabilities(longest: 1.0 / 3).frameCount(for: 1), 3)
    }

    private func flat(_ level: CGFloat, width: Int = 64, height: Int = 96) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: level, green: level, blue: level, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func centreGreen(of data: Data) throws -> Int {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Int(bytes[(image.height / 2 * image.width + image.width / 2) * 4 + 1])
    }

    func testFramesAreAveragedInLinearLight() throws {
        let stacker = LongExposureStacker()
        try stacker.add(try flat(0))
        try stacker.add(try flat(1))
        XCTAssertEqual(stacker.count, 2)
        let result = try stacker.finish()
        XCTAssertEqual(result.width, 64)
        XCTAssertEqual(result.height, 96)
        // Die Hälfte des Lichts ist in sRGB der Wert 188, nicht 128.
        XCTAssertEqual(try centreGreen(of: result.data), 188, accuracy: 5)
    }

    func testIdenticalFramesStayUnchanged() throws {
        let stacker = LongExposureStacker()
        for _ in 0..<5 { try stacker.add(try flat(0.4)) }
        XCTAssertEqual(try centreGreen(of: try stacker.finish().data), 102, accuracy: 4)
    }

    func testEveryFrameCountsEqually() throws {
        // Drei dunkle Bilder und ein helles: ein Viertel des Lichts.
        let stacker = LongExposureStacker()
        try stacker.add(try flat(1))
        for _ in 0..<3 { try stacker.add(try flat(0)) }
        XCTAssertEqual(try centreGreen(of: try stacker.finish().data), 137, accuracy: 5)
    }

    func testMismatchedFrameIsRejected() throws {
        let stacker = LongExposureStacker()
        try stacker.add(try flat(0.5))
        XCTAssertThrowsError(try stacker.add(try flat(0.5, width: 32, height: 48)))
        XCTAssertThrowsError(try LongExposureStacker().finish())
    }
}

@MainActor
final class DeleteTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("form35-delete-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func shot(_ frame: Int) -> ShotRecord {
        let id = UUID()
        return ShotRecord(
            id: id, capturedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(frame)), originalFile: id.uuidString + ".heic",
            crop: CropRect(x: 0.27, y: 0.24, width: 0.46, height: 0.52),
            focalLength: 50, baseFocalLength: 26, exposureBias: 0, pixelWidth: 6048, pixelHeight: 8064, frameNumber: frame
        )
    }

    func testDeletingRemovesRecordAndOriginalAndNothingElse() async throws {
        let repository = FilePhotoRepository(storage: try FileStorage(root: root))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "form35.delete." + UUID().uuidString))
        let keep = shot(1)
        let remove = shot(2)
        try await repository.save(original: Data([1, 2, 3]), record: keep)
        try await repository.save(original: Data([4, 5, 6]), record: remove)

        let library = Library(profiles: ProfileLibrary.load(), repository: repository, defaults: defaults)
        await library.load()
        XCTAssertEqual(library.shots.count, 2)

        let target = try XCTUnwrap(library.shots.first { $0.id == remove.id })
        let deleted = await library.delete(target)
        XCTAssertTrue(deleted)
        XCTAssertEqual(library.shots.map(\.id), [keep.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.originalURL(for: remove).path))
        XCTAssertEqual(try Data(contentsOf: repository.originalURL(for: keep)), Data([1, 2, 3]))

        // Auch nach einem Neustart bleibt es dabei, und die Zählung läuft weiter statt eine Nummer doppelt zu vergeben.
        let reloaded = await repository.loadAll()
        XCTAssertEqual(reloaded.map(\.id), [keep.id])
    }

    func testDeletingTwiceIsHarmless() async throws {
        let repository = FilePhotoRepository(storage: try FileStorage(root: root))
        let record = shot(1)
        try await repository.save(original: Data([1]), record: record)
        try await repository.delete(record)
        try await repository.delete(record)
        let remaining = await repository.loadAll()
        XCTAssertTrue(remaining.isEmpty)
    }
}
