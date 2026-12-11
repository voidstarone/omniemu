import XCTest
@testable import mamer

final class CabinetGridMetricsTests: XCTestCase {
    private let metrics = CabinetGridMetrics.cabinet

    func testColumnCountHonoursSectionInsets() {
        // Three 280-wide items with two 20 gaps need 880; add the 40 of
        // insets and the row first fits at 920.
        XCTAssertEqual(metrics.columnCount(forWidth: 920), 3)
        XCTAssertEqual(metrics.columnCount(forWidth: 919), 2, "insets eat into the row")
    }

    func testTrailingSpacingIsNotCounted() {
        // Two items need 580 inside the insets: 620 wide.
        XCTAssertEqual(metrics.columnCount(forWidth: 620), 2)
        XCTAssertEqual(metrics.columnCount(forWidth: 619), 1)
    }

    func testNarrowOrDegenerateWidthsYieldOneColumn() {
        XCTAssertEqual(metrics.columnCount(forWidth: 100), 1)
        XCTAssertEqual(metrics.columnCount(forWidth: 0), 1)
        XCTAssertEqual(metrics.columnCount(forWidth: -50), 1)
    }

    func testCabinetConstantsMatchTheShippedGrid() {
        XCTAssertEqual(metrics.itemWidth, GameTileStyle.cabinet.width)
        XCTAssertEqual(metrics.itemWidth, 280)
        XCTAssertEqual(metrics.interitemSpacing, 20)
        XCTAssertEqual(metrics.lineSpacing, 20)
    }
}
