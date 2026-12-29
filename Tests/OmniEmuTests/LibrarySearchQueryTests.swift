import XCTest
@testable import OmniEmu

final class LibrarySearchQueryTests: XCTestCase {
    private let library: [GameDefinition] = [
        .fixture(shortName: "tc2", title: "Time Crisis 2", emulatorID: "pcsx2", consoleKey: "ps2", consoleTitle: "PlayStation 2"),
        .fixture(shortName: "tc", title: "Time Crisis", emulatorID: "duckstation", consoleKey: "psx", consoleTitle: "PlayStation"),
        .fixture(shortName: "timecris", title: "Time Crisis (Arcade)", emulatorID: "mame", consoleKey: "arcade", consoleTitle: "Arcade"),
        .fixture(shortName: "ps2fan", title: "PS2 Tribute", emulatorID: "mame", consoleKey: "arcade", consoleTitle: "Arcade"),
    ]

    private func search(_ text: String) -> [String] {
        LibraryFilter.filtered(entries: library, filter: FilterState(search: text)).map(\.shortName)
    }

    func testConsoleKeyIsAPlatformFilterNotATitleWord() {
        XCTAssertEqual(search("ps2"), ["tc2"])
    }

    func testEmulatorIDIsAPlatformFilter() {
        XCTAssertEqual(search("MAME"), ["timecris", "ps2fan"])
    }

    func testPlatformWordCombinesWithTitleWords() {
        XCTAssertEqual(search("crisis ps2"), ["tc2"])
        XCTAssertEqual(search("ps1 time crisis"), ["tc"], "alias ps1 means psx")
    }

    func testArcadeAndGenesisStayTitleWords() {
        XCTAssertEqual(search("arcade"), ["timecris"], "matches the title, not every arcade game")
        let genesis: [GameDefinition] = [
            .fixture(shortName: "sonic", title: "Sonic", emulatorID: "retroarch", consoleKey: "genesis", consoleTitle: "Sega Genesis"),
            .fixture(shortName: "gen", title: "Genesis Rising", emulatorID: "mame", consoleKey: "arcade", consoleTitle: "Arcade"),
        ]
        let filtered = LibraryFilter.filtered(entries: genesis, filter: FilterState(search: "genesis")).map(\.shortName)
        XCTAssertEqual(filtered, ["gen"])
        XCTAssertEqual(LibraryFilter.filtered(entries: genesis, filter: FilterState(search: "megadrive")).map(\.shortName), ["sonic"])
    }

    func testPlatformMustBeAWholeSearchWord() {
        let games: [GameDefinition] = [
            .fixture(shortName: "zelda", title: "Zelda Quest", emulatorID: "retroarch", consoleKey: "nes", consoleTitle: "NES"),
            .fixture(shortName: "biz", title: "Business Quest", emulatorID: "mame", consoleKey: "arcade", consoleTitle: "Arcade"),
        ]
        let business = LibrarySearchQuery("business quest", platformsIn: games)
        XCTAssertEqual(business.platforms, [])
        XCTAssertEqual(business.text, "business quest")
        let nes = LibrarySearchQuery("nes quest", platformsIn: games)
        XCTAssertEqual(nes.platforms, ["nes"])
        XCTAssertEqual(LibraryFilter.filtered(entries: games, filter: FilterState(search: "nes quest")).map(\.shortName), ["zelda"])
    }

    func testSeveralPlatformWordsOrTogether() {
        XCTAssertEqual(search("ps2 psx"), ["tc2", "tc"])
    }

    func testPlatformMissingFromLibraryStaysATitleWord() {
        XCTAssertEqual(LibrarySearchQuery("snes crisis", platformsIn: library).text, "snes crisis")
        XCTAssertEqual(search("snes"), [])
    }

    func testSearchLeavesTheConsoleCheckboxesAlone() {
        let filter = FilterState(search: "ps2")
        _ = LibraryFilter.filtered(entries: library, filter: filter)
        XCTAssertTrue(filter.consoles.isEmpty)
    }

    func testQuickSearchWithOnlyAPlatformListsThatPlatform() {
        XCTAssertEqual(GameSearch.results(in: library, query: "psx", limit: 8).map(\.shortName), ["tc"])
    }
}
