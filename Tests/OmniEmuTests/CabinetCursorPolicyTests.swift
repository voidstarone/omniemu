import XCTest
@testable import OmniEmu

final class CabinetCursorPolicyTests: XCTestCase {
    private let screen = NSRect(x: 0, y: 0, width: 1920, height: 1080)

    func testHidesInsideTheCabinetScreen() {
        XCTAssertTrue(CabinetCursorPolicy.shouldHide(
            mouse: NSPoint(x: 960, y: 540), screenFrame: screen, revealBand: 52, menuTracking: false))
    }

    func testShowsInTheMenuBarAndTitleBarStrip() {
        XCTAssertFalse(CabinetCursorPolicy.shouldHide(
            mouse: NSPoint(x: 960, y: 1079), screenFrame: screen, revealBand: 52, menuTracking: false))
        XCTAssertFalse(CabinetCursorPolicy.shouldHide(
            mouse: NSPoint(x: 10, y: 1030), screenFrame: screen, revealBand: 52, menuTracking: false))
    }

    func testShowsWhileAMenuIsOpen() {
        XCTAssertFalse(CabinetCursorPolicy.shouldHide(
            mouse: NSPoint(x: 960, y: 540), screenFrame: screen, revealBand: 52, menuTracking: true))
    }

    func testShowsOnAnotherScreen() {
        XCTAssertFalse(CabinetCursorPolicy.shouldHide(
            mouse: NSPoint(x: 2500, y: 540), screenFrame: screen, revealBand: 52, menuTracking: false))
    }
}
