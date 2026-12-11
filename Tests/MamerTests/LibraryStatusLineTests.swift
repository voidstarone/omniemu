import XCTest
@testable import mamer

final class LibraryStatusLineTests: XCTestCase {
    func testSelectedGameShowsTitleYearAndPublisher() {
        let game = GameDefinition.fixture(title: "Time Crisis", year: "1995", publisher: "Namco")

        XCTAssertEqual(LibraryStatusLine.text(selected: game, isScanning: false), "Time Crisis  (1995)  Namco")
    }

    func testSelectedGameOmitsMissingOrEmptyParts() {
        let bare = GameDefinition.fixture(title: "Pong")
        let emptyStrings = GameDefinition.fixture(title: "Pong", year: "", publisher: "")

        XCTAssertEqual(LibraryStatusLine.text(selected: bare, isScanning: true), "Pong")
        XCTAssertEqual(LibraryStatusLine.text(selected: emptyStrings, isScanning: false), "Pong")
    }

    func testNoSelectionPromptsOrReportsScanning() {
        XCTAssertEqual(LibraryStatusLine.text(selected: nil, isScanning: false), "Select a game")
        XCTAssertEqual(LibraryStatusLine.text(selected: nil, isScanning: true), "Scanning…")
    }

    func testCountText() {
        XCTAssertEqual(LibraryStatusLine.countText(visibleGames: 0), "0 games")
        XCTAssertEqual(LibraryStatusLine.countText(visibleGames: 42), "42 games")
    }

    func testOverlayMessageOnlyWhileLibraryIsEmpty() {
        XCTAssertEqual(LibraryStatusLine.overlayMessage(isScanning: true, isEmpty: true), "Scanning game library…")
        XCTAssertEqual(
            LibraryStatusLine.overlayMessage(isScanning: false, isEmpty: true),
            "No games found. Add rom directories in config.plist."
        )
        XCTAssertNil(LibraryStatusLine.overlayMessage(isScanning: true, isEmpty: false))
        XCTAssertNil(LibraryStatusLine.overlayMessage(isScanning: false, isEmpty: false))
    }
}
