import CoreGraphics
import XCTest
@testable import Form35

final class ViewfinderGeometryTests: XCTestCase {
    private let normal: CGFloat = 0.75
    private let fullscreen: CGFloat = 393.0 / 852.0

    private func geometry(_ focal: CGFloat) -> ViewfinderGeometry {
        ViewfinderGeometry(sensorAspect: 0.75, baseFocalLength: 26, focalLength: focal)
    }

    func testFrameInSensorAt50mm() {
        let frame = geometry(50).frameInSensor
        XCTAssertEqual(frame.width, 0.46222, accuracy: 1e-4)
        XCTAssertEqual(frame.height, 0.52, accuracy: 1e-4)
        XCTAssertEqual(frame.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(frame.midY, 0.5, accuracy: 1e-9)
    }

    func testFrameKeepsTwoToThreeInPixels() {
        for focal in FocalLength.allCases {
            let frame = geometry(CGFloat(focal.rawValue)).frameInSensor
            let pixelAspect = (frame.width * 6048) / (frame.height * 8064)
            XCTAssertEqual(pixelAspect, 2.0 / 3.0, accuracy: 1e-6, "Brennweite \(focal.rawValue)")
        }
    }

    func testNormalViewfinderLeavesContextAt50mm() {
        let frame = geometry(50).frameInView(viewAspect: normal)
        XCTAssertEqual(frame.height, 0.84, accuracy: 1e-4)
        XCTAssertEqual(frame.width, 0.74667, accuracy: 1e-4)
    }

    func testNormalViewfinderShowsWholeSensorAt28mm() {
        let g = geometry(28)
        let visible = g.visibleSensorRect(viewAspect: normal)
        XCTAssertEqual(visible.width, 1, accuracy: 1e-9)
        XCTAssertEqual(visible.height, 1, accuracy: 1e-9)
        XCTAssertEqual(g.frameInView(viewAspect: normal).height, 0.92857, accuracy: 1e-4)
    }

    func testFullscreenKeepsTheSameCrop() {
        let g = geometry(50)
        XCTAssertEqual(g.frameInSensor, geometry(50).frameInSensor)
        let frame = g.frameInView(viewAspect: fullscreen)
        XCTAssertEqual(frame.width, 0.88, accuracy: 1e-4)
        XCTAssertEqual(frame.height, 0.60887, accuracy: 1e-4)
    }

    func testFullscreenFrameNeverLeavesTheScreen() {
        for focal in FocalLength.allCases {
            let frame = geometry(CGFloat(focal.rawValue)).frameInView(viewAspect: fullscreen)
            XCTAssertLessThanOrEqual(frame.width, 1 + 1e-9, "Brennweite \(focal.rawValue)")
            XCTAssertLessThanOrEqual(frame.height, 1 + 1e-9, "Brennweite \(focal.rawValue)")
        }
        let wide = geometry(35)
        XCTAssertEqual(wide.frameInView(viewAspect: fullscreen).width, 1, accuracy: 1e-6)
        XCTAssertEqual(wide.visibleSensorRect(viewAspect: fullscreen).height, 1.07365, accuracy: 1e-4)
    }

    func testFrameInViewMatchesSensorMapping() {
        // Die Rahmenecke im Sucher muss auf die Rahmenecke im Sensor fallen.
        for aspect in [normal, fullscreen] {
            for focal in FocalLength.allCases {
                let g = geometry(CGFloat(focal.rawValue))
                let inView = g.frameInView(viewAspect: aspect)
                let corner = g.sensorPoint(forViewPoint: CGPoint(x: inView.minX, y: inView.minY), viewAspect: aspect)
                XCTAssertEqual(corner.x, g.frameInSensor.minX, accuracy: 1e-9)
                XCTAssertEqual(corner.y, g.frameInSensor.minY, accuracy: 1e-9)
            }
        }
    }

    func testSensorInViewIsInverseOfVisibleRect() {
        let g = geometry(75)
        let visible = g.visibleSensorRect(viewAspect: normal)
        let sensor = g.sensorInView(viewAspect: normal)
        XCTAssertEqual(sensor.width * visible.width, 1, accuracy: 1e-9)
        XCTAssertEqual(sensor.midX, 0.5, accuracy: 1e-9)
    }

    func testFullBleedPutsTheFrameInsideTheViewport() {
        // Bildschirm 393 x 852, frei zwischen Leiste (oben 111) und Bedienzone (unten 226).
        let screen: CGFloat = 393.0 / 852.0
        let viewport = CGRect(x: 0, y: 111.0 / 852, width: 1, height: 515.0 / 852)
        for focal in FocalLength.allCases {
            let g = geometry(CGFloat(focal.rawValue))
            let layout = g.fullBleed(viewAspect: screen, viewport: viewport)
            XCTAssertGreaterThanOrEqual(layout.frame.minY, viewport.minY - 1e-9, "Brennweite \(focal.rawValue)")
            XCTAssertLessThanOrEqual(layout.frame.maxY, viewport.maxY + 1e-9, "Brennweite \(focal.rawValue)")
            XCTAssertLessThanOrEqual(layout.frame.width, 1 + 1e-9, "Brennweite \(focal.rawValue)")
            XCTAssertEqual(layout.frame.midX, 0.5, accuracy: 1e-9)

            // Der Rahmen auf dem Bildschirm muss denselben Sensorausschnitt zeigen, der gespeichert wird.
            let sensorX = layout.visible.minX + layout.frame.minX * layout.visible.width
            let sensorY = layout.visible.minY + layout.frame.minY * layout.visible.height
            let sensorW = layout.frame.width * layout.visible.width
            let sensorH = layout.frame.height * layout.visible.height
            XCTAssertEqual(sensorX, g.frameInSensor.minX, accuracy: 1e-9)
            XCTAssertEqual(sensorY, g.frameInSensor.minY, accuracy: 1e-9)
            XCTAssertEqual(sensorW, g.frameInSensor.width, accuracy: 1e-9)
            XCTAssertEqual(sensorH, g.frameInSensor.height, accuracy: 1e-9)
        }
    }

    func testFullBleedWithWholeViewAsViewportMatchesThePlainLayout() {
        let g = geometry(50)
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        let layout = g.fullBleed(viewAspect: fullscreen, viewport: whole)
        XCTAssertEqual(layout.frame, g.frameInView(viewAspect: fullscreen))
        XCTAssertEqual(layout.visible, g.visibleSensorRect(viewAspect: fullscreen))
    }

    func testMegapixels() {
        XCTAssertEqual(geometry(50).megapixels(sensorPixelWidth: 6048, sensorPixelHeight: 8064), 11.7224, accuracy: 1e-3)
    }

    func testFocalLengthBelowBaseDoesNotEnlarge() {
        let frame = ViewfinderGeometry(sensorAspect: 0.75, baseFocalLength: 26, focalLength: 20).frameInSensor
        XCTAssertEqual(frame.height, 1, accuracy: 1e-9)
    }

    func testEquivalentFocalLengthFromFieldOfView() {
        XCTAssertEqual(CameraCapabilities.equivalentFocalLength(horizontalFieldOfViewDegrees: 69.4), 26.0, accuracy: 0.05)
        XCTAssertEqual(CameraCapabilities.equivalentFocalLength(horizontalFieldOfViewDegrees: 0), 26)
    }
}
