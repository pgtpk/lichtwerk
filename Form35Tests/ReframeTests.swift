import CoreGraphics
import Metal
import XCTest
@testable import Form35

final class ReframeTests: XCTestCase {
    private let aspect = 2.0 / 3.0

    func testUntouchedFrameMapsEveryPointToItself() {
        let uniforms = ReframeMath.uniforms(Reframe(), aspect: aspect)
        for point in [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.3, y: 0.8)] {
            let source = uniforms.source(for: point)
            XCTAssertEqual(source.x, point.x, accuracy: 1e-5)
            XCTAssertEqual(source.y, point.y, accuracy: 1e-5)
        }
        XCTAssertTrue(Reframe().isIdentity)
        XCTAssertFalse(Reframe(rotation: 1).isIdentity)
    }

    /// Wie auch gezoomt, verschoben und gedreht wird: Der Ausschnitt verlässt das Bild nie.
    func testTheCropNeverLeavesTheImage() {
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)]
        for zoom in [1.0, 1.7, 3.0] {
            for rotation in [-15.0, -4.0, 0.0, 9.5, 15.0] {
                for x in [-1.0, 0.0, 1.0] {
                    for y in [-1.0, 0.4, 1.0] {
                        let uniforms = ReframeMath.uniforms(Reframe(zoom: zoom, x: x, y: y, rotation: rotation), aspect: aspect)
                        for corner in corners {
                            let source = uniforms.source(for: corner)
                            XCTAssertGreaterThanOrEqual(source.x, -1e-4, "zoom \(zoom) rot \(rotation) x \(x) y \(y)")
                            XCTAssertLessThanOrEqual(source.x, 1 + 1e-4, "zoom \(zoom) rot \(rotation) x \(x) y \(y)")
                            XCTAssertGreaterThanOrEqual(source.y, -1e-4, "zoom \(zoom) rot \(rotation) x \(x) y \(y)")
                            XCTAssertLessThanOrEqual(source.y, 1 + 1e-4, "zoom \(zoom) rot \(rotation) x \(x) y \(y)")
                        }
                    }
                }
            }
        }
    }

    func testZoomShowsTheMiddleAndShiftReachesTheEdge() {
        let centred = ReframeMath.uniforms(Reframe(zoom: 2), aspect: aspect)
        XCTAssertEqual(centred.source(for: CGPoint(x: 0, y: 0)).x, 0.25, accuracy: 1e-5)
        XCTAssertEqual(centred.source(for: CGPoint(x: 1, y: 1)).y, 0.75, accuracy: 1e-5)
        let left = ReframeMath.uniforms(Reframe(zoom: 2, x: -1), aspect: aspect)
        XCTAssertEqual(left.source(for: CGPoint(x: 0, y: 0.5)).x, 0, accuracy: 1e-5)
        XCTAssertEqual(left.source(for: CGPoint(x: 1, y: 0.5)).x, 0.5, accuracy: 1e-5)
    }

    func testValuesOutsideTheRangeAreClamped() {
        let frame = Reframe(zoom: 9, x: 4, y: -4, rotation: 80).clamped
        XCTAssertEqual(frame, Reframe(zoom: 3, x: 1, y: -1, rotation: 15))
        XCTAssertGreaterThan(ReframeMath.cover(rotation: 10, aspect: aspect), 1)
        XCTAssertEqual(ReframeMath.cover(rotation: 0, aspect: aspect), 1)
    }

    func testFrameTravelsWithTheDevelopment() throws {
        var settings = DevelopmentSettings()
        settings.reframe = Reframe(zoom: 1.5, x: 0.2, y: -0.1, rotation: 3)
        let decoded = try JSONDecoder().decode(DevelopmentSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.reframe, settings.reframe)
        XCTAssertNil(settings.cleared.reframe)
    }

    /// Links weiß, rechts schwarz. Zweifach vergrößert und ganz nach links geschoben, bleibt nur Weiß.
    func testReframePassCropsTheSource() throws {
        let renderer = try XCTUnwrap(FilmRenderer(bundle: Bundle(for: AppModel.self)))
        let width = 120
        let height = 180
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let source = try XCTUnwrap(renderer.makeSource(from: try XCTUnwrap(context.makeImage())))
        func gray(_ frame: Reframe, x: Int) throws -> Int {
            let aspect = Double(width) / Double(height)
            let result = try XCTUnwrap(renderer.reframe(source: source, uniforms: ReframeMath.uniforms(frame, aspect: aspect)))
            return Int(renderer.bytes(of: result)[(90 * width + x) * 4])
        }
        XCTAssertGreaterThan(try gray(Reframe(), x: 20), 240)
        XCTAssertLessThan(try gray(Reframe(), x: 100), 15)
        XCTAssertGreaterThan(try gray(Reframe(zoom: 2, x: -1), x: 100), 240, "Der Ausschnitt liegt ganz in der weißen Hälfte")
        XCTAssertLessThan(try gray(Reframe(zoom: 2, x: 1), x: 20), 15, "Und ganz in der schwarzen")
    }

    func testHistogramFollowsTheBrightness() throws {
        func image(gray: CGFloat) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(
                data: nil, width: 40, height: 60, bitsPerComponent: 8, bytesPerRow: 160,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            context.setFillColor(gray: gray, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
            return try XCTUnwrap(context.makeImage())
        }
        let dark = Histogram.luminance(of: try image(gray: 0.05), bins: 8)
        let light = Histogram.luminance(of: try image(gray: 0.95), bins: 8)
        XCTAssertEqual(dark.count, 8)
        XCTAssertEqual(dark.firstIndex(of: 1), 0)
        XCTAssertEqual(light.firstIndex(of: 1), 7)
        XCTAssertEqual(Histogram.luminance(of: try image(gray: 0.5), bins: 0), [])
    }
}
