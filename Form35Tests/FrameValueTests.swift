import XCTest
@testable import Form35

@MainActor
final class FrameValueTests: XCTestCase {
    private func makeModel() throws -> CameraModel {
        let suite = "form35.framevalue." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let library = Library(profiles: ProfileLibrary.load(), repository: nil, defaults: defaults)
        return CameraModel(session: CameraSession(renderer: nil), repository: nil, library: library, haptics: Haptics())
    }

    func testEverythingStartsAutomatic() throws {
        let model = try makeModel()
        XCTAssertEqual(model.mode, .auto)
        for value in FrameValue.allCases {
            XCTAssertFalse(model.isManual(value), value.rawValue)
            XCTAssertFalse(model.labels(for: value).isEmpty, value.rawValue)
            XCTAssertTrue(model.labels(for: value).indices.contains(model.index(for: value)), value.rawValue)
        }
        XCTAssertEqual(model.text(for: .focal), "50 mm")
        XCTAssertEqual(model.text(for: .focus), "AF")
    }

    func testFocalLengthIsSetOnItsScaleAndAFirmPressReturnsToFifty() throws {
        let model = try makeModel()
        model.setIndex(4, for: .focal)
        XCTAssertEqual(model.focal, .f90)
        XCTAssertTrue(model.isManual(.focal))
        XCTAssertEqual(model.index(for: .focal), 4)
        model.setIndex(99, for: .focal)
        XCTAssertEqual(model.focal, .f90, "Außerhalb der Skala ändert sich nichts")
        model.toggleAuto(.focal)
        XCTAssertEqual(model.focal, .f50)
        XCTAssertFalse(model.isManual(.focal))
    }

    func testApertureIsSetOnItsScaleAndAFirmPressReturnsToTheLensDefault() throws {
        let model = try makeModel()
        model.toggleAuto(.aperture)
        XCTAssertFalse(model.isManual(.aperture))
        let widest = try XCTUnwrap(LensProfile.apertures.firstIndex(of: LensProfile.apertures.min() ?? 0))
        model.setIndex(widest, for: .aperture)
        XCTAssertEqual(model.library.aperture, LensProfile.apertures.min())
        XCTAssertEqual(model.isManual(.aperture), LensProfile.apertures.min() != LensProfile.referenceAperture)
        model.toggleAuto(.aperture)
        XCTAssertEqual(model.library.aperture, LensProfile.referenceAperture)
    }

    func testWithoutACameraExposureAndFocusStayAutomatic() throws {
        let model = try makeModel()
        XCTAssertFalse(model.isAdjustable(.shutter))
        model.setIndex(2, for: .shutter)
        model.toggleAuto(.iso)
        model.toggleAuto(.focus)
        XCTAssertEqual(model.mode, .auto)
        XCTAssertFalse(model.manualFocus)
    }

    func testFocusScaleRunsFromNearToFar() throws {
        let labels = try makeModel().labels(for: .focus)
        XCTAssertEqual(labels.count, CameraModel.focusSteps + 1)
        XCTAssertEqual(labels.first, "Nah")
        XCTAssertEqual(labels.last, "Fern")
    }

    func testTorchHasTenStepsAndStaysInRange() {
        XCTAssertEqual(TorchLevel.steps, 10)
        XCTAssertEqual(TorchLevel(step: -3), .off)
        XCTAssertEqual(TorchLevel(step: 40), .full)
        XCTAssertEqual(TorchLevel(step: 5).fraction, 0.5)
        XCTAssertEqual(TorchLevel(step: 0).title, "Aus")
        XCTAssertEqual(TorchLevel(step: 7).title, "7")
    }
}
