import Clocks
import XCTest
@testable import OmniEmu

final class PressCoalescerTests: XCTestCase {
    /// Mutable fake clock the coalescer reads through its injected closure.
    private final class Clock: @unchecked Sendable {
        var now: TimeInterval = 100
    }

    func testEchoAtSameSpotWithinWindowIsDropped() {
        let clock = Clock()
        var coalescer = PressCoalescer<CGPoint>.nearby(window: 0.12, radius: 24, clock: StubUptimeClock { clock.now })

        XCTAssertTrue(coalescer.accept(CGPoint(x: 100, y: 100)))
        clock.now += 0.05
        XCTAssertFalse(coalescer.accept(CGPoint(x: 110, y: 90)))
    }

    func testPressAfterWindowIsAccepted() {
        let clock = Clock()
        var coalescer = PressCoalescer<CGPoint>.nearby(window: 0.12, radius: 24, clock: StubUptimeClock { clock.now })

        XCTAssertTrue(coalescer.accept(CGPoint(x: 100, y: 100)))
        clock.now += 0.12
        XCTAssertTrue(coalescer.accept(CGPoint(x: 100, y: 100)), "window is exclusive")
    }

    func testPressOutsideRadiusIsAccepted() {
        let clock = Clock()
        var coalescer = PressCoalescer<CGPoint>.nearby(window: 0.12, radius: 24, clock: StubUptimeClock { clock.now })

        XCTAssertTrue(coalescer.accept(CGPoint(x: 100, y: 100)))
        clock.now += 0.01
        XCTAssertTrue(coalescer.accept(CGPoint(x: 124, y: 100)), "radius is exclusive")
    }

    func testDroppedEchoDoesNotExtendTheWindow() {
        let clock = Clock()
        var coalescer = PressCoalescer<CGPoint>.nearby(window: 0.12, radius: 24, clock: StubUptimeClock { clock.now })

        XCTAssertTrue(coalescer.accept(CGPoint(x: 0, y: 0)))
        clock.now += 0.10
        XCTAssertFalse(coalescer.accept(CGPoint(x: 0, y: 0)))
        clock.now += 0.05 // 0.15 after the accepted press, 0.05 after the echo
        XCTAssertTrue(coalescer.accept(CGPoint(x: 0, y: 0)))
    }

    func testIdenticalCoalescerOnlyDropsTheSameValue() {
        let clock = Clock()
        var coalescer = PressCoalescer<CabinetBezelView.PanelControl>.identical(window: 0.12, clock: StubUptimeClock { clock.now })

        XCTAssertTrue(coalescer.accept(.select))
        clock.now += 0.05
        XCTAssertFalse(coalescer.accept(.select))
        XCTAssertTrue(coalescer.accept(.scroll(direction: 1)))
        clock.now += 0.05
        XCTAssertTrue(coalescer.accept(.select), "a different control in between resets the reference")
    }

    func testEchoDeliveredLateStillCoalescesByInputTime() {
        let clock = Clock()
        var coalescer = PressCoalescer<CabinetBezelView.PanelControl>.identical(window: 0.12, clock: StubUptimeClock { clock.now })

        XCTAssertTrue(coalescer.accept(.swapPanel(direction: 1), at: 100))
        // The handler stalled the main thread; the echo is handled 0.4 s
        // later but carries the same physical press time.
        clock.now = 100.4
        XCTAssertFalse(coalescer.accept(.swapPanel(direction: 1), at: 100.005))
    }

    func testDistinctPressesByInputTimeAreAccepted() {
        let clock = Clock()
        var coalescer = PressCoalescer<CGPoint>.nearby(window: 0.12, radius: 24, clock: StubUptimeClock { clock.now })

        XCTAssertTrue(coalescer.accept(CGPoint(x: 0, y: 0), at: 100))
        clock.now = 100.4
        XCTAssertTrue(coalescer.accept(CGPoint(x: 0, y: 0), at: 100.3))
    }
}
