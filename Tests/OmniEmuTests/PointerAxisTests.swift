import XCTest
@testable import OmniEmu

/// Pins the cursor axis arithmetic. `legacyApplyAxis` is the tracker's
/// former `applyAxis`, kept verbatim (minus the IOHIDElement) so the
/// extracted `PointerAxis` is checked against it value for value.
final class PointerAxisTests: XCTestCase {
    private static func legacyApplyAxis(value: Int, logicalMin: Int, logicalMax: Int, absolute: Bool,
                                        to position: inout Double, invert: Bool,
                                        filter: inout AxisFilter, time: Double) {
        let logicalMin = Double(logicalMin)
        let logicalMax = Double(logicalMax)
        guard logicalMax > logicalMin else { return }
        if absolute {
            let raw = (Double(value) - logicalMin) / (logicalMax - logicalMin)
            position = filter.apply(raw: raw, time: time)
        } else {
            let range = logicalMax - logicalMin
            let scale = range > 0 ? 0.004 / range : 0.001
            position += Double(value) * scale * (invert ? -1 : 1)
        }
        position = Swift.min(Swift.max(position, 0), 1)
    }

    private func assertMatchesLegacy(min: Int, max: Int, absolute: Bool, invert: Bool, values: [Int],
                                     file: StaticString = #filePath, line: UInt = #line) {
        var axis = PointerAxis(logicalMin: min, logicalMax: max, isAbsolute: absolute, invertsRelativeDeltas: invert)
        var position = 0.5
        var filter = AxisFilter()
        for (tick, value) in values.enumerated() {
            let time = 100 + Double(tick) / 125
            axis.apply(value, time: time)
            Self.legacyApplyAxis(value: value, logicalMin: min, logicalMax: max, absolute: absolute,
                                 to: &position, invert: invert, filter: &filter, time: time)
            XCTAssertEqual(axis.position, position, "tick \(tick)", file: file, line: line)
        }
    }

    func testAbsoluteAxisMatchesLegacyArithmetic() {
        assertMatchesLegacy(min: 0, max: 4095, absolute: true, invert: false,
                            values: [2048, 2100, 2300, 4095, 5000, 0, -20, 1024, 1030, 1029])
    }

    /// Y never inverts an absolute value: guns already report top-left.
    func testAbsoluteYMatchesLegacyArithmetic() {
        assertMatchesLegacy(min: 0, max: 1023, absolute: true, invert: true,
                            values: [10, 500, 1023, 700])
    }

    func testRelativeXMatchesLegacyArithmetic() {
        assertMatchesLegacy(min: -127, max: 127, absolute: false, invert: false,
                            values: [10, -3, 127, 127, -127, 0])
    }

    func testRelativeYMatchesLegacyArithmetic() {
        assertMatchesLegacy(min: -127, max: 127, absolute: false, invert: true,
                            values: [10, -3, 127, -127, 0])
    }

    func testDegenerateRangeIsIgnored() {
        assertMatchesLegacy(min: 0, max: 0, absolute: true, invert: false, values: [5, 10])
        var axis = PointerAxis(logicalMin: 10, logicalMax: 10, isAbsolute: false, invertsRelativeDeltas: false)
        axis.apply(100, time: 0)
        XCTAssertEqual(axis.position, 0.5)
    }

    func testStartsCentred() {
        let axis = PointerAxis(logicalMin: 0, logicalMax: 4095, isAbsolute: true, invertsRelativeDeltas: false)
        XCTAssertEqual(axis.position, 0.5)
    }

    /// The first absolute sample passes straight through the filter.
    func testFirstAbsoluteSampleIsExact() {
        var axis = PointerAxis(logicalMin: 0, logicalMax: 4000, isAbsolute: true, invertsRelativeDeltas: false)
        axis.apply(1000, time: 5)
        XCTAssertEqual(axis.position, 0.25, accuracy: 1e-12)
    }

    func testAbsoluteOutOfRangeIsClamped() {
        var axis = PointerAxis(logicalMin: 0, logicalMax: 100, isAbsolute: true, invertsRelativeDeltas: false)
        axis.apply(250, time: 0)
        XCTAssertEqual(axis.position, 1)
    }

    func testRelativeYDeltaUpMovesCursorUp() {
        var axis = PointerAxis(logicalMin: -127, logicalMax: 127, isAbsolute: false, invertsRelativeDeltas: true)
        axis.apply(127, time: 0)
        XCTAssertLessThan(axis.position, 0.5)
    }

    func testInitFromLayoutAxis() {
        let layout = PointerDeviceLayout.Axis(elementIndex: 3, logicalMin: 0, logicalMax: 1023, isAbsolute: true)
        let axis = PointerAxis(layout, invertsRelativeDeltas: true)
        XCTAssertEqual(axis.logicalMin, 0)
        XCTAssertEqual(axis.logicalMax, 1023)
        XCTAssertTrue(axis.isAbsolute)
        XCTAssertTrue(axis.invertsRelativeDeltas)
    }
}

final class AxisNormalizerTests: XCTestCase {
    func testAbsolutePositionMapsRangeOntoUnitInterval() {
        XCTAssertEqual(AxisNormalizer.absolutePosition(raw: 0, logicalMin: 0, logicalMax: 4095), 0)
        XCTAssertEqual(AxisNormalizer.absolutePosition(raw: 4095, logicalMin: 0, logicalMax: 4095), 1)
        XCTAssertEqual(AxisNormalizer.absolutePosition(raw: 150, logicalMin: 100, logicalMax: 200), 0.5)
    }

    func testAbsolutePositionIsNotClamped() {
        XCTAssertEqual(AxisNormalizer.absolutePosition(raw: 300, logicalMin: 100, logicalMax: 200), 2)
    }

    func testRelativeStepScalesByRange() {
        XCTAssertEqual(AxisNormalizer.relativeStep(raw: 10, logicalMin: -127, logicalMax: 127, inverted: false)!,
                       10 * 0.004 / 254, accuracy: 1e-15)
        XCTAssertEqual(AxisNormalizer.relativeStep(raw: 10, logicalMin: -127, logicalMax: 127, inverted: true)!,
                       -10 * 0.004 / 254, accuracy: 1e-15)
    }

    func testEmptyRangeHasNoMapping() {
        XCTAssertNil(AxisNormalizer.absolutePosition(raw: 1, logicalMin: 5, logicalMax: 5))
        XCTAssertNil(AxisNormalizer.relativeStep(raw: 1, logicalMin: 5, logicalMax: 4, inverted: false))
    }

    func testClamp() {
        XCTAssertEqual(AxisNormalizer.clamp(-0.2), 0)
        XCTAssertEqual(AxisNormalizer.clamp(0.3), 0.3)
        XCTAssertEqual(AxisNormalizer.clamp(1.7), 1)
    }
}
