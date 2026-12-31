import CoreGraphics
import XCTest
@testable import Form35

/// Rechnen auf der GPU. Wo der Simulator kein Metal anbietet, werden die Tests übersprungen und als solche gemeldet.
final class RendererTests: XCTestCase {
    private func makeRenderer() throws -> FilmRenderer {
        guard let renderer = FilmRenderer() else {
            throw XCTSkip("Metal steht in dieser Umgebung nicht zur Verfügung.")
        }
        return renderer
    }

    private func flatImage(width: Int, height: Int, value: UInt8) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let level = CGFloat(value) / 255
        context.setFillColor(red: level, green: level, blue: level, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func bytes(of image: CGImage) throws -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    private func develop(_ renderer: FilmRenderer, image: CGImage, film: FilmProfile, seed: UInt32, width: Int, height: Int) throws -> [UInt8] {
        let source = try XCTUnwrap(renderer.makeSource(from: image))
        let view = RenderView.still(outputSize: CGSize(width: width, height: height), sourceWidth: image.width)
        let uniforms = FilmMath.uniforms(film: film, lens: .neutral, settings: .neutral, seed: seed, view: view)
        let result = try XCTUnwrap(renderer.render(source: source, uniforms: uniforms, width: width, height: height))
        XCTAssertEqual(result.width, width)
        XCTAssertEqual(result.height, height)
        return try bytes(of: result)
    }

    func testShaderMatchesTheSwiftCurve() throws {
        let renderer = try makeRenderer()
        let image = try flatImage(width: 64, height: 96, value: 119)
        let pixels = try develop(renderer, image: image, film: .fallback, seed: 1, width: 64, height: 96)

        let linear = pow(119.0 / 255, 2.2)
        let expected = FilmMath.tone(log10(linear / 0.18), contrast: 1, toe: 0, shoulder: 0.8, black: 0, white: 1) * 255
        let centre = (48 * 64 + 32) * 4
        XCTAssertEqual(Double(pixels[centre]), expected, accuracy: 3)
        XCTAssertEqual(pixels[centre], pixels[centre + 1])
        XCTAssertEqual(pixels[centre], pixels[centre + 2])
    }

    func testSameSeedGivesTheSameGrain() throws {
        let renderer = try makeRenderer()
        let film = ProfileLibrary.load().film("berlin3200")
        let image = try flatImage(width: 96, height: 144, value: 128)
        let first = try develop(renderer, image: image, film: film, seed: 4711, width: 96, height: 144)
        let second = try develop(renderer, image: image, film: film, seed: 4711, width: 96, height: 144)
        let other = try develop(renderer, image: image, film: film, seed: 4712, width: 96, height: 144)
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, other)
    }

    func testGrainIsVisibleButNotAPattern() throws {
        let renderer = try makeRenderer()
        let film = ProfileLibrary.load().film("berlin3200")
        let image = try flatImage(width: 96, height: 144, value: 128)
        let pixels = try develop(renderer, image: image, film: film, seed: 9, width: 96, height: 144)
        let greens = stride(from: 1, to: pixels.count, by: 4).map { Double(pixels[$0]) }
        let mean = greens.reduce(0, +) / Double(greens.count)
        let deviation = (greens.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(greens.count)).squareRoot()
        XCTAssertGreaterThan(deviation, 2)
        // Zwei benachbarte Zeilen dürfen nicht identisch sein.
        XCTAssertNotEqual(Array(pixels[0..<96 * 4]), Array(pixels[96 * 4..<96 * 8]))
    }

    func testTonalityDoesNotDependOnOutputSize() throws {
        let renderer = try makeRenderer()
        let film = ProfileLibrary.load().film("color400")
        var quiet = film
        quiet.grain.amplitude = 0
        let image = try flatImage(width: 240, height: 360, value: 150)
        let small = try develop(renderer, image: image, film: quiet, seed: 1, width: 60, height: 90)
        let large = try develop(renderer, image: image, film: quiet, seed: 1, width: 240, height: 360)
        let a = (45 * 60 + 30) * 4
        let b = (180 * 240 + 120) * 4
        for channel in 0..<3 {
            XCTAssertEqual(Double(small[a + channel]), Double(large[b + channel]), accuracy: 2)
        }
    }
}
