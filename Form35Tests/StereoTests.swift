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
