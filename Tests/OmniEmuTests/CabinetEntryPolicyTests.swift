import XCTest
@testable import OmniEmu

final class CabinetEntryPolicyTests: XCTestCase {
    func testFirstEntryWithoutCalibrationCalibratesFirst() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(cabinetActive: false, hasAimCalibration: false, skippingCalibration: false),
            .calibrateThenEnter
        )
    }

    /// Esc on the first-run calibration overlay must reach cabinet mode
    /// instead of reopening the overlay.
    func testSkippingCalibrationEntersTheCabinetDirectly() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(cabinetActive: false, hasAimCalibration: false, skippingCalibration: true),
            .toggle
        )
    }

    func testEntryWithSavedCalibrationTogglesDirectly() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(cabinetActive: false, hasAimCalibration: true, skippingCalibration: false),
            .toggle
        )
    }

    func testLeavingTheCabinetNeverCalibrates() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(cabinetActive: true, hasAimCalibration: false, skippingCalibration: false),
            .toggle
        )
    }
}
