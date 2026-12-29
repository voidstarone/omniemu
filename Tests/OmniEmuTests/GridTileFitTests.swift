import XCTest
@testable import OmniEmu

final class GridTileFitTests: XCTestCase {
    private let fit = GridTileFit(idealWidth: 200, spacing: 18)

    func testAnEvenRowKeepsTheIdealWidth() {
        XCTAssertEqual(fit.tileWidth(forWidth: 5 * 200 + 4 * 18), 200)
    }

    func testTilesShrinkWhenOneMoreColumnAlmostFits() {
        let row: CGFloat = 5 * 200 + 4 * 18 - 40
        XCTAssertEqual(fit.columnCount(forWidth: row), 5)
        XCTAssertEqual(fit.tileWidth(forWidth: row), 192)
    }

    func testTilesGrowIntoRoomTooSmallForAnotherColumn() {
        let row: CGFloat = 5 * 200 + 4 * 18 + 40
        XCTAssertEqual(fit.columnCount(forWidth: row), 5)
        XCTAssertEqual(fit.tileWidth(forWidth: row), 208)
    }

    func testEveryWidthFillsItsRowWithNearlyIdealTiles() {
        for width in stride(from: CGFloat(600), through: 3000, by: 1) {
            let columns = CGFloat(fit.columnCount(forWidth: width))
            let tile = fit.tileWidth(forWidth: width)
            let used = columns * tile + (columns - 1) * fit.spacing
            XCTAssertLessThanOrEqual(used, width)
            XCTAssertLessThan(width - used, columns, "at \(width)")
            XCTAssertTrue((160...240).contains(tile), "\(tile) at \(width)")
        }
    }

    func testNarrowGridsStayWithinTheLimits() {
        for width in stride(from: CGFloat(1), to: 600, by: 1) {
            XCTAssertTrue((160...240).contains(fit.tileWidth(forWidth: width)))
        }
        XCTAssertEqual(fit.tileWidth(forWidth: 0), 200, "before the first layout")
    }
}
