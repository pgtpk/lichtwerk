import CoreGraphics
import Metal
import XCTest
@testable import Form35

final class LightMaskTests: XCTestCase {
    func testNewMaskChangesNothing() {
        let mask = LightMask()
        XCTAssertTrue(mask.isNeutral)
        XCTAssertEqual(mask.data.count, LightMask.width * LightMask.height)
        XCTAssertEqual(mask.value(x: 10, y: 10), 0)
        XCTAssertEqual(mask.value(x: -1, y: 10), 0, "Außerhalb des Rasters gilt: unverändert")
    }

    func testDodgingLightensAroundThePointAndFadesOut() {
        var mask = LightMask()
        for _ in 0..<6 { mask.paint(at: CGPoint(x: 0.5, y: 0.5), radius: 0.1, amount: 0.1) }
        let centre = mask.value(x: LightMask.width / 2, y: LightMask.height / 2)
        let halfway = mask.value(x: LightMask.width / 2 + 6, y: LightMask.height / 2)
        let outside = mask.value(x: LightMask.width / 2 + 20, y: LightMask.height / 2)
        XCTAssertGreaterThan(centre, 0.4)
        XCTAssertGreaterThan(halfway, 0)
        XCTAssertLessThan(halfway, centre, "Der Rand ist weich")
        XCTAssertEqual(outside, 0)
        XCTAssertFalse(mask.isNeutral)
    }

    func testBurningDarkensAndStaysInRange() {
        var mask = LightMask()
        for _ in 0..<200 { mask.paint(at: CGPoint(x: 0.2, y: 0.2), radius: 0.08, amount: -0.2) }
        let value = mask.value(x: Int(0.2 * Double(LightMask.width)), y: Int(0.2 * Double(LightMask.height)))
        XCTAssertEqual(value, -1, accuracy: 0.01)
    }

    func testDodgeAndBurnCancelOut() {
        var mask = LightMask()
        mask.paint(at: CGPoint(x: 0.5, y: 0.5), radius: 0.1, amount: 0.2)
        mask.paint(at: CGPoint(x: 0.5, y: 0.5), radius: 0.1, amount: -0.2)
        XCTAssertTrue(mask.isNeutral)
    }

    func testAStrokeCoversTheWholeLine() {
        var mask = LightMask()
        mask.stroke(from: CGPoint(x: 0.1, y: 0.5), to: CGPoint(x: 0.9, y: 0.5), radius: 0.05, amount: 0.3)
        let y = LightMask.height / 2
        for x in stride(from: 14, through: 106, by: 4) {
            XCTAssertGreaterThan(mask.value(x: x, y: y), 0, "Lücke bei \(x)")
        }
        XCTAssertEqual(mask.value(x: LightMask.width / 2, y: 10), 0, "Abseits der Linie bleibt es unverändert")
    }

    func testMaskTravelsWithTheDevelopmentAndIsDroppedOnReset() throws {
        var mask = LightMask()
        mask.paint(at: CGPoint(x: 0.3, y: 0.7), radius: 0.1, amount: 0.2)
        var settings = DevelopmentSettings(exposure: 0.5)
        settings.light = mask
        let decoded = try JSONDecoder().decode(DevelopmentSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
        XCTAssertEqual(decoded.light, mask)
        XCTAssertNil(settings.cleared.light, "Zurück zum Original nimmt auch das gemalte Licht")
        // Eine Maske fremder Größe wird verworfen, nicht falsch gelesen.
        let foreign = try JSONEncoder().encode(Data(repeating: 200, count: 12))
        XCTAssertTrue(try JSONDecoder().decode(LightMask.self, from: foreign).isNeutral)
    }

    /// Mittelgraue Fläche, links aufgehellt, rechts abgedunkelt, die Mitte unberührt.
    func testLightPassLightensAndDarkensTheSource() throws {
        let renderer = try XCTUnwrap(FilmRenderer(bundle: Bundle(for: AppModel.self)))
        let width = 120
        let height = 180
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let source = try XCTUnwrap(renderer.makeSource(from: try XCTUnwrap(context.makeImage())))
        var mask = LightMask()
        for _ in 0..<20 {
            mask.paint(at: CGPoint(x: 0.2, y: 0.5), radius: 0.12, amount: 0.1)
            mask.paint(at: CGPoint(x: 0.8, y: 0.5), radius: 0.12, amount: -0.1)
        }
        let result = try XCTUnwrap(renderer.light(source: source, mask: mask))
        let before = renderer.bytes(of: source)
        let after = renderer.bytes(of: result)
        func gray(_ bytes: [UInt8], x: Int) -> Int { Int(bytes[(90 * width + x) * 4]) }
        XCTAssertGreaterThan(gray(after, x: 24), gray(before, x: 24) + 30, "Abgewedelt ist heller")
        XCTAssertLessThan(gray(after, x: 96), gray(before, x: 96) - 30, "Nachbelichtet ist dunkler")
        XCTAssertEqual(gray(after, x: 60), gray(before, x: 60), accuracy: 2, "Die Mitte bleibt")
    }
}
