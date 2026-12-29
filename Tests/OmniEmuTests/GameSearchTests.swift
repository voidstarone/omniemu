import XCTest
@testable import OmniEmu

final class GameSearchTests: XCTestCase {
    private func games(_ titles: [String]) -> [GameDefinition] {
        titles.enumerated().map { .fixture(shortName: "g\($0.offset)", title: $0.element) }
    }

    func testEmptyQueryFindsNothing() {
        XCTAssertEqual(GameSearch.results(in: games(["Time Crisis"]), query: "  ", limit: 8), [])
    }

    func testRanksTitlePrefixThenWordStartThenSubstring() {
        let library = games(["Metal Slug", "Time Crisis", "Crisis Zone", "Crisisland"])
        let titles = GameSearch.results(in: library, query: "cris", limit: 8).map(\.title)
        XCTAssertEqual(titles, ["Crisis Zone", "Crisisland", "Time Crisis"])
    }

    func testMultiWordQueryMatchesAtWordStart() {
        let library = games(["Pacrisis 2", "Time Crisis 2"])
        let titles = GameSearch.results(in: library, query: "crisis 2", limit: 8).map(\.title)
        XCTAssertEqual(titles, ["Time Crisis 2", "Pacrisis 2"])
    }

    func testCaseInsensitiveAndLimited() {
        let library = games(["House of the Dead", "house of the dead 2", "The House of the Dead III"])
        XCTAssertEqual(GameSearch.results(in: library, query: "HOUSE", limit: 2).map(\.title), ["House of the Dead", "house of the dead 2"])
    }
}
