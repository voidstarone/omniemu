import XCTest
@testable import mamer

final class CabinetGridMetricsTests: XCTestCase {
    private let metrics = CabinetGridMetrics.cabinet

    func testColumnCountHonoursSectionInsets() {
        // Three 330-wide items with two 14 gaps need 1018; add the 40 of
        // insets and the row first fits at 1058.
        XCTAssertEqual(metrics.columnCount(forWidth: 1058), 3)
        XCTAssertEqual(metrics.columnCount(forWidth: 1057), 2, "insets eat into the row")
    }

    func testTrailingSpacingIsNotCounted() {
        // Two items need 674 inside the insets: 714 wide.
        XCTAssertEqual(metrics.columnCount(forWidth: 714), 2)
        XCTAssertEqual(metrics.columnCount(forWidth: 713), 1)
    }

    func testNarrowOrDegenerateWidthsYieldOneColumn() {
        XCTAssertEqual(metrics.columnCount(forWidth: 100), 1)
        XCTAssertEqual(metrics.columnCount(forWidth: 0), 1)
        XCTAssertEqual(metrics.columnCount(forWidth: -50), 1)
    }

    func testCabinetConstantsMatchTheShippedGrid() {
        XCTAssertEqual(metrics.itemSize, CGSize(width: 330, height: 286))
        XCTAssertEqual(metrics.interitemSpacing, 14)
        XCTAssertEqual(metrics.lineSpacing, 14)
    }
}
