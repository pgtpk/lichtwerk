import CoreGraphics
import XCTest
@testable import Form35

final class SolarCalculatorTests: XCTestCase {
    private let berlin = (latitude: 52.52, longitude: 13.405)

    private func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Größte Höhe der Sonne an einem Tag, im Minutenraster gesucht.
    private func culmination(on day: Date) -> SunPosition {
        (0..<240).map { SolarCalculator.position(at: day.addingTimeInterval(Double($0) * 60), latitude: berlin.latitude, longitude: berlin.longitude) }
            .max { $0.elevation < $1.elevation }!
    }

    func testNoonHeightMatchesLatitudeAndSeason() {
        // Mittagshöhe = 90° − Breite ± Schiefe der Ekliptik.
        XCTAssertEqual(culmination(on: utc(2026, 6, 21, 9)).elevation, 90 - 52.52 + 23.44, accuracy: 0.1)
        XCTAssertEqual(culmination(on: utc(2026, 12, 21, 9)).elevation, 90 - 52.52 - 23.44, accuracy: 0.1)
    }

    func testSunStandsSouthAtNoonEastInTheMorningWestInTheEvening() {
        XCTAssertEqual(culmination(on: utc(2026, 6, 21, 9)).azimuth, 180, accuracy: 1)
        let morning = SolarCalculator.position(at: utc(2026, 6, 21, 4), latitude: berlin.latitude, longitude: berlin.longitude)
        let evening = SolarCalculator.position(at: utc(2026, 6, 21, 18), latitude: berlin.latitude, longitude: berlin.longitude)
        XCTAssertEqual(morning.azimuth, 62.6, accuracy: 1)
        XCTAssertEqual(evening.azimuth, 294.4, accuracy: 1)
        XCTAssertGreaterThan(morning.elevation, 0)
        XCTAssertGreaterThan(evening.elevation, 0)
    }

    func testEquinoxAtTheEquator() {
        let sunrise = SolarCalculator.position(at: utc(2026, 3, 20, 6, 7), latitude: 0, longitude: 0)
        let noon = SolarCalculator.position(at: utc(2026, 3, 20, 12, 7), latitude: 0, longitude: 0)
        XCTAssertEqual(sunrise.elevation, 0, accuracy: 1)
        XCTAssertEqual(sunrise.azimuth, 90, accuracy: 1)
        XCTAssertGreaterThan(noon.elevation, 89)
    }

    func testNextWindowsOnAWinterEveningInBerlin() throws {
        let now = utc(2026, 12, 31, 19)
        let golden = try XCTUnwrap(SolarCalculator.window(.golden, from: now, latitude: berlin.latitude, longitude: berlin.longitude))
        let blue = try XCTUnwrap(SolarCalculator.window(.blue, from: now, latitude: berlin.latitude, longitude: berlin.longitude))
        // Am nächsten Morgen: erst die blaue, dann die goldene Stunde.
        XCTAssertEqual(blue.start.timeIntervalSince(utc(2027, 1, 1, 6, 36)), 0, accuracy: 180)
        XCTAssertEqual(golden.start.timeIntervalSince(utc(2027, 1, 1, 6, 52)), 0, accuracy: 180)
        XCTAssertEqual(blue.end.timeIntervalSince(golden.start), 0, accuracy: 120)
        XCTAssertEqual(golden.end.timeIntervalSince(golden.start) / 60, 89, accuracy: 4)
        XCTAssertFalse(golden.contains(now))
        XCTAssertEqual(SolarCalculator.countdown(to: golden, now: now), "in 11:52")
    }

    func testRunningWindowReportsItsBeginning() throws {
        let inside = utc(2027, 1, 1, 7, 30)
        let golden = try XCTUnwrap(SolarCalculator.window(.golden, from: inside, latitude: berlin.latitude, longitude: berlin.longitude))
        XCTAssertTrue(golden.contains(inside))
        XCTAssertLessThan(golden.start, inside)
        XCTAssertEqual(golden.start.timeIntervalSince(utc(2027, 1, 1, 6, 52)), 0, accuracy: 180)
        XCTAssertTrue(SolarCalculator.countdown(to: golden, now: inside).hasPrefix("noch 0:"))
    }

    func testNoBlueHourUnderTheMidnightSun() {
        XCTAssertNil(SolarCalculator.window(.blue, from: utc(2026, 6, 21, 12), latitude: 69.65, longitude: 18.96))
    }

    func testBearingRelativeToTheCamera() {
        XCTAssertEqual(SolarCalculator.relativeBearing(azimuth: 180, heading: 180), 0)
        XCTAssertEqual(SolarCalculator.relativeBearing(azimuth: 190, heading: 180), 10)
        XCTAssertEqual(SolarCalculator.relativeBearing(azimuth: 10, heading: 350), 20)
        XCTAssertEqual(SolarCalculator.relativeBearing(azimuth: 350, heading: 10), -20)
        XCTAssertEqual(abs(SolarCalculator.relativeBearing(azimuth: 0, heading: 180)), 180)
    }

    func testCompassPoints() {
        XCTAssertEqual(SolarCalculator.compassPoint(0), "N")
        XCTAssertEqual(SolarCalculator.compassPoint(44), "NO")
        XCTAssertEqual(SolarCalculator.compassPoint(180), "S")
        XCTAssertEqual(SolarCalculator.compassPoint(359), "N")
        XCTAssertEqual(SolarCalculator.compassPoint(-90), "W")
    }
}

final class InfoSettingsTests: XCTestCase {
    func testCleanViewfinderIsTheDefaultAndInfoIconsAreOff() throws {
        let suite = "form35.pref." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Pref.registerDefaults(defaults)
        XCTAssertTrue(defaults.bool(forKey: Pref.cleanViewfinder))
        XCTAssertEqual(defaults.double(forKey: Pref.idleDelay), 3)
        XCTAssertFalse(Pref.anyInfoEnabled(defaults))
        XCTAssertFalse(defaults.bool(forKey: Pref.stampOnExport), "Nichts kommt ungefragt ins Bild")
        defaults.set(true, forKey: Pref.showSun)
        XCTAssertTrue(Pref.anyInfoEnabled(defaults))
    }

    func testIdlePolicy() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let policy = IdlePolicy(enabled: true, delay: 3)
        XCTAssertFalse(policy.shouldHide(lastActivity: start, now: start.addingTimeInterval(2.9), blocked: false))
        XCTAssertTrue(policy.shouldHide(lastActivity: start, now: start.addingTimeInterval(3), blocked: false))
        XCTAssertFalse(policy.shouldHide(lastActivity: start, now: start.addingTimeInterval(60), blocked: true), "Während einer Einstellung blendet nichts aus")
        XCTAssertFalse(IdlePolicy(enabled: false, delay: 3).shouldHide(lastActivity: start, now: start.addingTimeInterval(60), blocked: false))
    }

    func testPlaceStampText() {
        let berlin = PlaceStamp(name: "Berlin", latitude: 52.52, longitude: 13.405)
        XCTAssertEqual(berlin.text(withCoordinates: false), "Berlin")
        XCTAssertEqual(berlin.text(withCoordinates: true), "Berlin · 52.5200° N, 13.4050° O")
        let unnamed = PlaceStamp(name: nil, latitude: -33.8688, longitude: -70.6693)
        XCTAssertEqual(unnamed.text(withCoordinates: false), "33.8688° S, 70.6693° W")
    }

    func testStampChangesOnlyTheCornerAndKeepsTheSize() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 400, height: 600, bitsPerComponent: 8, bytesPerRow: 1600,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        let plain = try XCTUnwrap(context.makeImage())
        let stamped = Exporter.stamp(plain, text: "Berlin")
        XCTAssertEqual(stamped.width, 400)
        XCTAssertEqual(stamped.height, 600)

        func pixels(_ image: CGImage) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 400 * 600 * 4)
            let target = try XCTUnwrap(CGContext(
                data: &bytes, width: 400, height: 600, bitsPerComponent: 8, bytesPerRow: 1600,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            target.draw(image, in: CGRect(x: 0, y: 0, width: 400, height: 600))
            return bytes
        }
        let before = try pixels(plain)
        let after = try pixels(stamped)
        func differs(rows: Range<Int>) -> Bool {
            rows.contains { row in (0..<400).contains { before[(row * 400 + $0) * 4] != after[(row * 400 + $0) * 4] } }
        }
        XCTAssertTrue(differs(rows: 540..<600), "Der Stempel steht unten")
        XCTAssertFalse(differs(rows: 0..<500), "Der Rest des Bilds bleibt unberührt")
    }

    func testRecordKeepsThePlace() throws {
        let id = UUID()
        var shot = ShotRecord(
            id: id, capturedAt: Date(timeIntervalSince1970: 1_800_000_000), originalFile: "a.heic",
            crop: CropRect(x: 0, y: 0, width: 1, height: 1), focalLength: 50, baseFocalLength: 26,
            exposureBias: 0, pixelWidth: 4000, pixelHeight: 6000
        )
        XCTAssertNil(shot.place)
        shot.place = PlaceStamp(name: "Berlin", latitude: 52.52, longitude: 13.405)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(ShotRecord.self, from: encoder.encode(shot)).place, shot.place)
    }
}
