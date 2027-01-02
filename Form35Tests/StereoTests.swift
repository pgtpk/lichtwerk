import CoreGraphics
import ImageIO
import XCTest
@testable import Form35

final class StereoTests: XCTestCase {
    /// Ein Muster aus groben, unregelmäßigen Flächen, an dem sich Verschiebungen eindeutig messen lassen.
    private func pattern(width: Int, height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        var state: UInt64 = 42
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) % 1000) / 1000
        }
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for _ in 0..<260 {
            context.setFillColor(red: next(), green: next(), blue: next(), alpha: 1)
            context.fillEllipse(in: CGRect(x: next() * CGFloat(width), y: next() * CGFloat(height), width: 12 + next() * 40, height: 12 + next() * 40))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func difference(_ a: CGImage, _ b: CGImage) throws -> Double {
        XCTAssertEqual(a.width, b.width)
        XCTAssertEqual(a.height, b.height)
        func gray(_ image: CGImage) throws -> [UInt8] {
            var pixels = [UInt8](repeating: 0, count: image.width * image.height)
            let context = try XCTUnwrap(CGContext(
                data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return pixels
        }
        let x = try gray(a)
        let y = try gray(b)
        return zip(x, y).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(max(x.count, 1))
    }

    func testCommonCropsShareOneSize() throws {
        let crops = try XCTUnwrap(StereoMath.commonCrops(
            size: CGSize(width: 240, height: 360), offsets: [.zero, CGPoint(x: 12, y: -5), CGPoint(x: -8, y: 3)]
        ))
        XCTAssertEqual(crops.count, 3)
        XCTAssertEqual(crops[0], CGRect(x: 12, y: 3, width: 220, height: 352))
        XCTAssertEqual(crops[1], CGRect(x: 0, y: 8, width: 220, height: 352))
        XCTAssertEqual(crops[2], CGRect(x: 20, y: 0, width: 220, height: 352))
        // Zu wenig Überdeckung ergibt kein Bild.
        XCTAssertNil(StereoMath.commonCrops(size: CGSize(width: 240, height: 360), offsets: [.zero, CGPoint(x: 200, y: 0)]))
        XCTAssertNil(StereoMath.commonCrops(size: .zero, offsets: [.zero]))
    }

    func testSweepGoesThereAndBack() {
        XCTAssertEqual(StereoMath.sweep(count: 2), [0, 1])
        XCTAssertEqual(StereoMath.sweep(count: 4), [0, 1, 2, 3, 2, 1])
        XCTAssertEqual(StereoMath.sweep(count: 1), [0])
        XCTAssertEqual(StereoMath.sweep(count: 0), [])
    }

    func testAlignmentLaysShiftedPicturesOnTopOfEachOther() throws {
        let scene = try pattern(width: 320, height: 460)
        // Zwei Ausschnitte derselben Szene, der zweite um 12 Punkte nach rechts und 6 nach unten versetzt.
        let reference = try XCTUnwrap(scene.cropping(to: CGRect(x: 20, y: 30, width: 240, height: 360)))
        let floating = try XCTUnwrap(scene.cropping(to: CGRect(x: 32, y: 36, width: 240, height: 360)))
        let before = try difference(reference, floating)
        guard let offset = StereoComposer.offset(of: floating, relativeTo: reference) else {
            throw XCTSkip("Vision richtet in dieser Umgebung keine Bilder aus.")
        }
        XCTAssertEqual(Double(offset.x), 12, accuracy: 1.5, "gemessen: \(offset)")
        XCTAssertEqual(Double(offset.y), 6, accuracy: 1.5, "gemessen: \(offset)")
        let aligned = StereoComposer.aligned([reference, floating])
        XCTAssertEqual(aligned.count, 2)
        let after = try difference(aligned[0], aligned[1])
        XCTAssertLessThan(after, before * 0.3, "vorher \(before), nachher \(after)")
    }

    func testAlignmentUndoesTurnAndScale() throws {
        let scene = try pattern(width: 320, height: 460)
        let reference = try XCTUnwrap(scene.cropping(to: CGRect(x: 40, y: 50, width: 240, height: 360)))
        // Dieselbe Szene, leicht gedreht, größer und versetzt: wie aus einer zweiten Hand.
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 240, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.translateBy(x: 120, y: 180)
        context.rotate(by: 2.5 * .pi / 180)
        context.scaleBy(x: 1.04, y: 1.04)
        context.translateBy(x: -120 + 5, y: -180 - 4)
        context.draw(scene, in: CGRect(x: -40, y: -50, width: 320, height: 460))
        let floating = try XCTUnwrap(context.makeImage())
        let region = CGRect(x: 40, y: 60, width: 160, height: 240)
        let before = StereoComposer.difference(reference, floating, in: region)
        guard StereoComposer.homography(of: floating, relativeTo: reference, in: region) != nil else {
            throw XCTSkip("Vision richtet in dieser Umgebung keine Bilder aus.")
        }
        let result = StereoComposer.registered(floating, to: reference, in: region)
        let after = StereoComposer.difference(reference, result.image, in: region)
        XCTAssertLessThan(after, before * 0.5, "vorher \(before), nachher \(after)")
        XCTAssertGreaterThan(result.valid.width, 120)
    }

    func testRegistrationNeverMakesItWorse() throws {
        let scene = try pattern(width: 240, height: 360)
        let region = CGRect(x: 60, y: 90, width: 120, height: 180)
        let result = StereoComposer.registered(scene, to: scene, in: region)
        XCTAssertEqual(StereoComposer.difference(scene, result.image, in: region), 0, accuracy: 1.5)
    }

    func testDepthMovesNearAndFarApartAndKeepsTheFocusStill() throws {
        // Links nah, rechts fern, in der Mitte die Schärfeebene.
        let width = 60
        let height = 40
        var values = [Float](repeating: 0.5, count: 6 * 4)
        for y in 0..<4 {
            values[y * 6] = 1
            values[y * 6 + 1] = 1
            values[y * 6 + 4] = 0
            values[y * 6 + 5] = 0
        }
        let depth = try XCTUnwrap(DepthMap(width: 6, height: 4, values: values))
        let relief = DepthParallax.relief(depth, width: width, height: height, focus: 0.5)
        XCTAssertEqual(relief[20 * width + 2], 0.5, accuracy: 0.01)
        XCTAssertEqual(relief[20 * width + 30], 0, accuracy: 0.01)
        XCTAssertEqual(relief[20 * width + 57], -0.5, accuracy: 0.01)

        // Ein Verlauf von links nach rechts: Verschobene Stellen bekommen einen anderen Wert.
        var source = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                for channel in 0..<3 { source[(y * width + x) * 4 + channel] = UInt8(x * 4) }
            }
        }
        let moved = DepthParallax.shifted(source, relief: relief, width: width, height: height, amount: 6)
        let row = 20 * width
        XCTAssertEqual(moved[(row + 30) * 4], source[(row + 30) * 4])
        XCTAssertGreaterThan(moved[(row + 5) * 4], source[(row + 5) * 4])
        XCTAssertLessThan(moved[(row + 55) * 4], source[(row + 55) * 4])
        XCTAssertEqual(DepthParallax.shifted(source, relief: relief, width: width, height: height, amount: 0), source)

        let image = try pattern(width: width, height: height)
        XCTAssertEqual(DepthParallax.frames(image: image, depth: depth, focus: 0.5, count: 5).count, 5)
        XCTAssertTrue(DepthParallax.frames(image: image, depth: depth, focus: 0.5, count: 1).isEmpty)
    }

    func testAnaglyphTakesRedFromTheLeft() throws {
        func plain(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(
                data: nil, width: 8, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 12))
            return try XCTUnwrap(context.makeImage())
        }
        let image = try XCTUnwrap(StereoComposer.anaglyph(left: try plain(1, 0, 0), right: try plain(0, 1, 1)))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertGreaterThan(pixel[0], 240)
        XCTAssertGreaterThan(pixel[1], 240)
        XCTAssertGreaterThan(pixel[2], 240)
        XCTAssertNil(StereoComposer.anaglyph(left: try plain(1, 0, 0), right: try pattern(width: 20, height: 20)))
    }

    func testWiggleIsAnAnimatedGIF() throws {
        let scene = try pattern(width: 120, height: 180)
        let data = try XCTUnwrap(StereoComposer.gif([scene, scene, scene]))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 4)
        XCTAssertNil(StereoComposer.gif([scene]))
    }
}
