import XCTest
@testable import OmniEmu

final class GridNavigationTests: XCTestCase {
    func testHorizontalStepMovesOneItem() {
        XCTAssertEqual(GridNavigation.nextIndex(from: 5, dx: 1, dy: 0, columns: 4, count: 20), 6)
        XCTAssertEqual(GridNavigation.nextIndex(from: 5, dx: -1, dy: 0, columns: 4, count: 20), 4)
    }

    func testVerticalStepMovesOneRow() {
        // dy is +1 for up.
        XCTAssertEqual(GridNavigation.nextIndex(from: 5, dx: 0, dy: -1, columns: 4, count: 20), 9)
        XCTAssertEqual(GridNavigation.nextIndex(from: 5, dx: 0, dy: 1, columns: 4, count: 20), 1)
    }

    func testStepsOffTheGridGoNowhere() {
        XCTAssertNil(GridNavigation.nextIndex(from: 0, dx: -1, dy: 0, columns: 4, count: 20))
        XCTAssertNil(GridNavigation.nextIndex(from: 19, dx: 1, dy: 0, columns: 4, count: 20))
        XCTAssertNil(GridNavigation.nextIndex(from: 2, dx: 0, dy: 1, columns: 4, count: 20))
        XCTAssertNil(GridNavigation.nextIndex(from: 17, dx: 0, dy: -1, columns: 4, count: 20))
    }

    func testFirstStepWithNoSelectionStartsAtAnEnd() {
        XCTAssertEqual(GridNavigation.nextIndex(from: nil, dx: 1, dy: 0, columns: 4, count: 20), 0)
        XCTAssertEqual(GridNavigation.nextIndex(from: nil, dx: 0, dy: -1, columns: 4, count: 20), 0)
        XCTAssertEqual(GridNavigation.nextIndex(from: nil, dx: -1, dy: 0, columns: 4, count: 20), 19)
        XCTAssertEqual(GridNavigation.nextIndex(from: nil, dx: 0, dy: 1, columns: 4, count: 20), 19)
    }

    func testEmptyGridAndNoDirectionGoNowhere() {
        XCTAssertNil(GridNavigation.nextIndex(from: nil, dx: 1, dy: 0, columns: 4, count: 0))
        XCTAssertNil(GridNavigation.nextIndex(from: 3, dx: 0, dy: 0, columns: 4, count: 20))
    }
}
