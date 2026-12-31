import XCTest
@testable import Lichtwerk

final class ExposureFormatTests: XCTestCase {
    func testClassicShutterSpeeds() {
        XCTAssertEqual(ExposureFormat.shutter(1.0 / 125), "1/125")
        XCTAssertEqual(ExposureFormat.shutter(1.0 / 121), "1/125")
        XCTAssertEqual(ExposureFormat.shutter(1.0 / 8000), "1/8000")
    }

    func testIntermediateShutterSpeeds() {
        XCTAssertEqual(ExposureFormat.shutter(1.0 / 90), "1/90")
        XCTAssertEqual(ExposureFormat.shutter(1.0 / 347), "1/350")
    }

    func testLongExposures() {
        XCTAssertEqual(ExposureFormat.shutter(1), "1 s")
        XCTAssertEqual(ExposureFormat.shutter(2.5), "2.5 s")
        XCTAssertEqual(ExposureFormat.shutter(0), "–")
    }

    func testStops() {
        XCTAssertEqual(ExposureFormat.stops(0), "±0.0")
        XCTAssertEqual(ExposureFormat.stops(1.0 / 3), "+0.3")
        XCTAssertEqual(ExposureFormat.stops(-1), "−1.0")
    }

    func testBiasScale() {
        XCTAssertEqual(ExposureBias.values.count, 19)
        XCTAssertEqual(ExposureBias.values[ExposureBias.zeroIndex], 0)
        XCTAssertEqual(ExposureBias.values.first, -3)
        XCTAssertEqual(ExposureBias.values.last, 3)
    }
}
