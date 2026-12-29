import XCTest
@testable import OmniEmu

final class AxisFilterTests: XCTestCase {
    /// The first sample passes through unchanged: a fresh device starts at
    /// its true position instead of easing in from 0.
    func testFirstSamplePassesThrough() {
        var filter = AxisFilter()
        XCTAssertEqual(filter.apply(raw: 0.73, time: 100.0), 0.73, accuracy: 0.0001)
    }

    /// A constant raw value converges to it from any starting point.
    func testConstantInputConverges() {
        var filter = AxisFilter()
        var out = filter.apply(raw: 0.1, time: 0)
        for tick in 1...120 {
            out = filter.apply(raw: 0.9, time: Double(tick) / 125.0)
        }
        XCTAssertEqual(out, 0.9, accuracy: 0.005)
    }

    /// Alternating jitter around a mean is attenuated well below the raw
    /// amplitude while the mean is preserved.
    func testHighFrequencyJitterIsAttenuated() {
        var filter = AxisFilter()
        var out = filter.apply(raw: 0.5, time: 0)
        var last = out
        for tick in 1...200 {
            let raw = tick % 2 == 0 ? 0.5 + 0.05 : 0.5 - 0.05
            last = out
            out = filter.apply(raw: raw, time: Double(tick) / 125.0)
        }
        XCTAssertEqual(out, 0.5, accuracy: 0.01)
        // The settled output barely moves: jitter is smoothed out.
        XCTAssertLessThan(abs(out - last), 0.005)
    }

    /// A large step is followed quickly: lag stays bounded even though the
    /// resting cutoff is low. (Step-and-hold settles at the resting
    /// cutoff; sustained motion is what raises it.)
    func testStepResponseHasBoundedLag() {
        var filter = AxisFilter()
        _ = filter.apply(raw: 0.2, time: 0)
        var out = 0.2
        for tick in 1...10 {
            out = filter.apply(raw: 0.8, time: Double(tick) / 125.0)
        }
        // After 80 ms the filtered value is most of the way there.
        XCTAssertGreaterThan(out, 0.5)
    }

    /// A huge time gap (stall, sleep) must not blow up the speed estimate
    /// or pin the output; the filter recovers on the next normal tick.
    func testLargeTimeGapRecovers() {
        var filter = AxisFilter()
        var out = filter.apply(raw: 0.4, time: 0)
        out = filter.apply(raw: 0.4, time: 0.008)
        out = filter.apply(raw: 0.4, time: 10.0)
        XCTAssertEqual(out, 0.4, accuracy: 0.001)
    }
}
