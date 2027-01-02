import XCTest
@testable import Form35

final class AutoFrameTests: XCTestCase {
    /// Ein Bild mit einer Kante, die um `degrees` im Uhrzeigersinn geneigt ist: oben dunkel, unten hell.
    private func horizon(tilted degrees: Double, width: Int = 200, height: Int = 300) -> [UInt8] {
        edge(width: width, height: height) { x, y in
            (y * cos(degrees * .pi / 180) - x * sin(degrees * .pi / 180))
        }
    }

    /// Eine weiche Kante wie in einem Foto: dunkel, wo `distance` negativ ist, hell, wo sie positiv ist.
    private func edge(width: Int, height: Int, distance: (Double, Double) -> Double) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let d = distance(Double(x - width / 2), Double(y - height / 2))
                pixels[y * width + x] = UInt8(40 + 170 * min(max(0.5 + d / 4, 0), 1))
            }
        }
        return pixels
    }

    func testTiltIsFoundWithItsDirection() throws {
        for degrees in [-7.0, -2.0, 3.0, 6.0] {
            let found = try XCTUnwrap(Straighten.tilt(pixels: horizon(tilted: degrees), width: 200, height: 300))
            XCTAssertEqual(found, degrees, accuracy: 0.8, "Neigung \(degrees)")
        }
    }

    func testLevelPictureStaysLevel() throws {
        let found = try XCTUnwrap(Straighten.tilt(pixels: horizon(tilted: 0), width: 200, height: 300))
        XCTAssertEqual(found, 0, accuracy: 0.3)
    }

    func testVerticalEdgesCountToo() throws {
        // Eine Hauswand: links dunkel, rechts hell, um 4° im Uhrzeigersinn gekippt.
        let width = 200
        let height = 300
        let angle = 4.0 * .pi / 180
        let pixels = edge(width: width, height: height) { x, y in x * cos(angle) + y * sin(angle) }
        let found = try XCTUnwrap(Straighten.tilt(pixels: pixels, width: width, height: height))
        XCTAssertEqual(found, 4, accuracy: 0.8)
    }

    func testNoEdgesNoAnswer() {
        XCTAssertNil(Straighten.tilt(pixels: [UInt8](repeating: 128, count: 200 * 300), width: 200, height: 300))
        XCTAssertNil(Straighten.tilt(pixels: [], width: 0, height: 0))
        // Eine Diagonale ist Absicht, kein Versehen.
        XCTAssertNil(Straighten.tilt(pixels: horizon(tilted: 35), width: 200, height: 300))
    }

    func testStraighteningLevelsTheSampledPicture() throws {
        // Das Bild durch den Ausschnitt mit der gefundenen Drehung gelesen, steht gerade.
        let width = 200
        let height = 300
        let source = horizon(tilted: 5, width: width, height: height)
        let tilt = try XCTUnwrap(Straighten.tilt(pixels: source, width: width, height: height))
        let uniforms = ReframeMath.uniforms(Reframe(rotation: tilt), aspect: Double(width) / Double(height))
        var turned = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let p = uniforms.source(for: CGPoint(x: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height)))
                // Zwischen den Bildpunkten gemittelt, wie es der Shader tut.
                let fx = min(max(Double(p.x) * Double(width) - 0.5, 0), Double(width - 2))
                let fy = min(max(Double(p.y) * Double(height) - 0.5, 0), Double(height - 2))
                let x0 = Int(fx)
                let y0 = Int(fy)
                let ax = fx - Double(x0)
                let ay = fy - Double(y0)
                func value(_ dx: Int, _ dy: Int) -> Double { Double(source[(y0 + dy) * width + x0 + dx]) }
                let top = value(0, 0) * (1 - ax) + value(1, 0) * ax
                let bottom = value(0, 1) * (1 - ax) + value(1, 1) * ax
                turned[y * width + x] = UInt8((top * (1 - ay) + bottom * ay).rounded())
            }
        }
        let rest = try XCTUnwrap(Straighten.tilt(pixels: turned, width: width, height: height))
        XCTAssertEqual(rest, 0, accuracy: 0.8)
    }

    func testQuarterTurnsMoveTheCorners() {
        let aspect = 2.0 / 3.0
        func source(_ turns: Int, _ x: Double, _ y: Double) -> CGPoint {
            ReframeMath.uniforms(Reframe(turns: turns), aspect: aspect).source(for: CGPoint(x: x, y: y))
        }
        func assertPoint(_ point: CGPoint, _ x: Double, _ y: Double, line: UInt = #line) {
            XCTAssertEqual(Double(point.x), x, accuracy: 1e-5, line: line)
            XCTAssertEqual(Double(point.y), y, accuracy: 1e-5, line: line)
        }
        // Im Uhrzeigersinn: Die linke obere Ecke der Ausgabe zeigt die linke untere der Aufnahme.
        assertPoint(source(1, 0, 0), 0, 1)
        assertPoint(source(1, 1, 0), 0, 0)
        assertPoint(source(2, 0, 0), 1, 1)
        assertPoint(source(3, 0, 0), 1, 0)
        assertPoint(source(4, 0.25, 0.75), 0.25, 0.75)
        assertPoint(source(-1, 0, 0), 1, 0)
    }

    func testQuarterTurnKeepsTheCropInsideThePicture() {
        for turns in 0..<4 {
            for rotation in [-15.0, 0, 9] {
                let uniforms = ReframeMath.uniforms(Reframe(zoom: 1.7, x: 1, y: -1, rotation: rotation, turns: turns), aspect: 2.0 / 3.0)
                for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)] {
                    let p = uniforms.source(for: corner)
                    XCTAssertTrue((-1e-4...1 + 1e-4).contains(Double(p.x)) && (-1e-4...1 + 1e-4).contains(Double(p.y)), "\(turns) \(rotation) \(p)")
                }
            }
        }
    }

    func testTurningFourTimesIsNoTurn() {
        var frame = Reframe()
        XCTAssertFalse(frame.turned.isIdentity)
        XCTAssertTrue(frame.turned.swapsSides)
        XCTAssertFalse(frame.turned.turned.swapsSides)
        for _ in 0..<4 { frame = frame.turned }
        XCTAssertTrue(frame.isIdentity)
        XCTAssertNil(frame.turns)
    }

    func testDragFollowsTheTurnedPicture() {
        let right = Reframe(turns: 1).sourceDirection(dx: 1, dy: 0)
        XCTAssertEqual(right.x, 0)
        XCTAssertEqual(right.y, -1)
        let plain = Reframe().sourceDirection(dx: 0.3, dy: -0.2)
        XCTAssertEqual(plain.x, 0.3)
        XCTAssertEqual(plain.y, -0.2)
    }

    func testOlderCropsStillLoad() throws {
        let stored = Data(#"{"zoom":1.5,"x":0.2,"y":-0.1,"rotation":3}"#.utf8)
        let frame = try JSONDecoder().decode(Reframe.self, from: stored)
        XCTAssertEqual(frame.quarter, 0)
        XCTAssertEqual(frame.rotation, 3)
    }

    func testFramingCentresOnTheSubject() throws {
        let aspect = 2.0 / 3.0
        let subject = CGRect(x: 0.55, y: 0.5, width: 0.3, height: 0.3)
        let frame = try XCTUnwrap(ReframeMath.framing(subject: subject, keeping: Reframe(), aspect: aspect))
        XCTAssertGreaterThan(frame.zoom, 1.5)
        let uniforms = ReframeMath.uniforms(frame, aspect: aspect)
        let centre = uniforms.source(for: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(Double(centre.x), 0.7, accuracy: 0.02)
        XCTAssertEqual(Double(centre.y), 0.65, accuracy: 0.02)
        // Das Motiv liegt ganz im Ausschnitt.
        let topLeft = uniforms.source(for: .zero)
        let bottomRight = uniforms.source(for: CGPoint(x: 1, y: 1))
        XCTAssertLessThanOrEqual(Double(topLeft.x), 0.55)
        XCTAssertLessThanOrEqual(Double(topLeft.y), 0.5)
        XCTAssertGreaterThanOrEqual(Double(bottomRight.x), 0.85)
        XCTAssertGreaterThanOrEqual(Double(bottomRight.y), 0.8)
    }

    func testFramingLeavesFullPicturesAlone() {
        XCTAssertNil(ReframeMath.framing(subject: CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9), keeping: Reframe(), aspect: 2.0 / 3.0))
        XCTAssertNil(ReframeMath.framing(subject: .zero, keeping: Reframe(), aspect: 2.0 / 3.0))
    }

    func testFramingKeepsRotationAndTurns() throws {
        let current = Reframe(rotation: 4, turns: 1)
        let frame = try XCTUnwrap(ReframeMath.framing(subject: CGRect(x: 0.1, y: 0.1, width: 0.25, height: 0.25), keeping: current, aspect: 2.0 / 3.0))
        XCTAssertEqual(frame.rotation, 4)
        XCTAssertEqual(frame.quarter, 1)
        XCTAssertLessThan(frame.x, 0)
        XCTAssertLessThan(frame.y, 0)
    }

    func testRecipeBringsTheLookAndKeepsThePicture() {
        var own = DevelopmentSettings(exposure: 0.3, filter: .red, aperture: 2.8, focusX: 0.2, focusY: 0.7)
        own.reframe = Reframe(zoom: 2, turns: 1)
        var recipe = DevelopmentSettings(exposure: -0.5, grade: 1, filter: .yellow, aperture: 8)
        recipe.reframe = Reframe(rotation: 10)
        let result = own.applying(recipe)
        XCTAssertEqual(result.exposure, -0.5)
        XCTAssertEqual(result.grade, 1)
        XCTAssertEqual(result.filter, .yellow)
        XCTAssertEqual(result.aperture, 2.8)
        XCTAssertEqual(result.focusX, 0.2)
        XCTAssertEqual(result.reframe, own.reframe)
        XCTAssertNil(result.light)
    }

    func testOriginalKeepsItsFormatInTheName() {
        var shot = ShotRecord(
            id: UUID(), capturedAt: Date(timeIntervalSince1970: 1_800_000_000), originalFile: "ABC.dng",
            crop: CropRect(x: 0, y: 0, width: 1, height: 1), focalLength: 50, baseFocalLength: 26,
            exposureBias: 0, pixelWidth: 4000, pixelHeight: 6000
        )
        shot.frameNumber = 7
        XCTAssertEqual(Exporter.originalFileName(shot: shot, roll: nil), "form35-r000-07-original.dng")
    }
}
