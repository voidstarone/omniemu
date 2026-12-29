import XCTest
@testable import OmniEmu

final class SindenModeToggleTests: XCTestCase {
    /// A config without a Sinden section means the mode is off, so the first
    /// toggle has to turn it on rather than land on "off" again.
    func testFirstToggleFromNoConfigTurnsTheModeOn() {
        XCTAssertTrue(SindenModeToggle.toggled(nil).enabled)
    }

    func testToggleFlipsAnExistingConfig() {
        XCTAssertFalse(SindenModeToggle.toggled(SindenBorderConfig(enabled: true)).enabled)
        XCTAssertTrue(SindenModeToggle.toggled(SindenBorderConfig(enabled: false)).enabled)
    }

    func testToggleKeepsTheBorderThickness() {
        let toggled = SindenModeToggle.toggled(SindenBorderConfig(enabled: false, borderThickness: 0.045))
        XCTAssertEqual(toggled.borderThickness, 0.045, accuracy: 0.000_001)
    }

    func testNilConfigMeansTheModeIsOff() {
        XCTAssertFalse(SindenModeToggle.isEnabled(nil))
        XCTAssertTrue(SindenModeToggle.isEnabled(SindenBorderConfig(enabled: true)))
        XCTAssertFalse(SindenModeToggle.isEnabled(SindenBorderConfig(enabled: false)))
    }
}
