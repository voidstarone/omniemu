import XCTest
@testable import OmniEmu

final class LibraryStatusLineTests: XCTestCase {
    func testSelectedGameShowsTitleYearAndPublisher() {
        let game = GameDefinition.fixture(title: "Time Crisis", year: "1995", publisher: "Namco")

        XCTAssertEqual(LibraryStatusLine.text(selected: game), "Time Crisis  (1995)  Namco")
    }

    func testSelectedGameOmitsMissingOrEmptyParts() {
        let bare = GameDefinition.fixture(title: "Pong")
        let emptyStrings = GameDefinition.fixture(title: "Pong", year: "", publisher: "")

        XCTAssertEqual(LibraryStatusLine.text(selected: bare), "Pong")
        XCTAssertEqual(LibraryStatusLine.text(selected: emptyStrings), "Pong")
    }

    func testNoSelectionPromptsOrReportsScanning() {
        XCTAssertEqual(LibraryStatusLine.text(selected: nil), "Select a game")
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
