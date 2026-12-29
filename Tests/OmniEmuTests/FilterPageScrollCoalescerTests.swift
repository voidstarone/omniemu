import XCTest
@testable import OmniEmu

final class FilterPageScrollCoalescerTests: XCTestCase {
    func testFirstActivationIsAccepted() {
        var coalescer = FilterPageScrollCoalescer(window: 0.12)

        XCTAssertTrue(coalescer.accept(at: 100))
    }

    func testActivationInsideWindowIsDropped() {
        var coalescer = FilterPageScrollCoalescer(window: 0.12)
        XCTAssertTrue(coalescer.accept(at: 100))

        XCTAssertFalse(coalescer.accept(at: 100.05))
        XCTAssertFalse(coalescer.accept(at: 100.11))
    }

    func testActivationAfterWindowIsAccepted() {
        var coalescer = FilterPageScrollCoalescer(window: 0.12)
        XCTAssertTrue(coalescer.accept(at: 100))

        XCTAssertTrue(coalescer.accept(at: 100.13))
    }

    func testDroppedActivationDoesNotExtendTheWindow() {
        var coalescer = FilterPageScrollCoalescer(window: 0.12)
        XCTAssertTrue(coalescer.accept(at: 100))
        XCTAssertFalse(coalescer.accept(at: 100.10))

        // Measured from the accepted press at 100, not the dropped one.
        XCTAssertTrue(coalescer.accept(at: 100.20))
    }

    func testNoneAcceptsEveryActivation() {
        var coalescer = FilterPageScrollCoalescer.none

        XCTAssertTrue(coalescer.accept(at: 100))
        XCTAssertTrue(coalescer.accept(at: 100))
        XCTAssertTrue(coalescer.accept(at: 100.001))
    }

    func testDefaultPolicyIsTheMouseModeGunPressWindow() {
        XCTAssertEqual(FilterPageScrollCoalescer.mouseModeGunPress.window, 0.12)
    }
}
