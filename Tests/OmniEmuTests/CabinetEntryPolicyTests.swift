import XCTest
@testable import OmniEmu

final class CabinetEntryPolicyTests: XCTestCase {
    func testFirstEntryWithoutCalibrationCalibratesFirst() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(isOffered: true, cabinetActive: false, hasAimCalibration: false, skippingCalibration: false),
            .calibrateThenEnter
        )
    }

    /// Esc on the first-run calibration overlay must reach cabinet mode
    /// instead of reopening the overlay.
    func testSkippingCalibrationEntersTheCabinetDirectly() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(isOffered: true, cabinetActive: false, hasAimCalibration: false, skippingCalibration: true),
            .toggle
        )
    }

    func testEntryWithSavedCalibrationTogglesDirectly() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(isOffered: true, cabinetActive: false, hasAimCalibration: true, skippingCalibration: false),
            .toggle
        )
    }

    func testLeavingTheCabinetNeverCalibrates() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(isOffered: true, cabinetActive: true, hasAimCalibration: false, skippingCalibration: false),
            .toggle
        )
    }

    func testTurnedOffItCanOnlyBeLeft() {
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(isOffered: false, cabinetActive: false, hasAimCalibration: false, skippingCalibration: true),
            .stay
        )
        XCTAssertEqual(
            CabinetEntryPolicy.toggleAction(isOffered: false, cabinetActive: true, hasAimCalibration: true, skippingCalibration: false),
            .toggle
        )
    }

    func testOmniEmuStartsInItOnlyWhileItIsTurnedOn() {
        XCTAssertTrue(CabinetEntryPolicy.opensAtLaunch(isOffered: true, wasActive: true))
        XCTAssertFalse(CabinetEntryPolicy.opensAtLaunch(isOffered: false, wasActive: true))
        XCTAssertFalse(CabinetEntryPolicy.opensAtLaunch(isOffered: true, wasActive: false))
    }
}
