import XCTest
@testable import OmniEmu

final class CabinetGridMetricsTests: XCTestCase {
    private let metrics = CabinetGridMetrics.cabinet

    func testColumnCountHonoursSectionInsets() {
        // Three 280-wide items with two 20 gaps and the 40 of insets need
        // 920; half a column less is where two becomes the closer fit.
        XCTAssertEqual(metrics.columnCount(forWidth: 920), 3)
        XCTAssertEqual(metrics.columnCount(forWidth: 770), 3)
        XCTAssertEqual(metrics.columnCount(forWidth: 769), 2, "insets eat into the row")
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
