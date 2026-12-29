import XCTest
@testable import OmniEmu

final class SevenSegmentTests: XCTestCase {
    func testDigitShapes() {
        XCTAssertEqual(SevenSegment.segments(for: 0), [.a, .b, .c, .d, .e, .f])
        XCTAssertEqual(SevenSegment.segments(for: 1), [.b, .c])
        XCTAssertEqual(SevenSegment.segments(for: 4), [.b, .c, .f, .g])
        XCTAssertEqual(SevenSegment.segments(for: 7), [.a, .b, .c])
        XCTAssertEqual(SevenSegment.segments(for: 8).count, 7)
        XCTAssertTrue(SevenSegment.segments(for: 12).isEmpty)
    }

    func testEveryDigitHasADistinctShape() {
        let shapes = Set((0...9).map { SevenSegment.segments(for: $0) })
        XCTAssertEqual(shapes.count, 10)
    }

    func testDigitsAreZeroPaddedAndClamped() {
        XCTAssertEqual(SevenSegment.digits(of: 0, count: 2), [0, 0])
        XCTAssertEqual(SevenSegment.digits(of: 7, count: 2), [0, 7])
        XCTAssertEqual(SevenSegment.digits(of: 42, count: 2), [4, 2])
        XCTAssertEqual(SevenSegment.digits(of: 250, count: 2), [9, 9])
        XCTAssertEqual(SevenSegment.digits(of: -3, count: 2), [0, 0])
    }

    @MainActor
    func testDisplayRemembersItsValue() {
        let display = SevenSegmentDisplayNode(digits: 2)
        XCTAssertEqual(display.value, 0)
        display.show(15)
        XCTAssertEqual(display.value, 15)
    }
}
