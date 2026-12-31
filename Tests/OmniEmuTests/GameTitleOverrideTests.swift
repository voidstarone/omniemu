import Clocks
import XCTest
@testable import OmniEmu

/// Custom titles and sort titles from Get Info: how they are stored, which
/// title a game shows and sorts by, and how the library orders and finds
/// retitled games.
@MainActor
final class GameTitleOverrideTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private func tempURL() -> URL {
        fs.temporaryDirectory
            .appendingPathComponent("omniemu-titles-\(UUID().uuidString)")
            .appendingPathComponent("game-info.json")
    }

    private func game(_ title: String, id: String? = nil) -> GameDefinition {
        .fixture(shortName: id ?? title.lowercased(), title: title, mediaPath: "/roms/\(id ?? title).zip")
    }

    // MARK: - Storage

    func testOldOverridesFileWithoutTitleKeysDecodes() throws {
        let json = #"{"mame:outrun":{"year":"1986","genre":"Racing"}}"#
        let decoded = try JSONDecoder().decode([String: GameInfoOverrides].self, from: Data(json.utf8))
        let outrun = try XCTUnwrap(decoded["mame:outrun"])
        XCTAssertNil(outrun.customTitle)
        XCTAssertNil(outrun.sortTitle)
        XCTAssertEqual(outrun.year, "1986")
    }

    func testOldOverridesFileLoadsInStore() throws {
        let url = tempURL()
        try fs.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fs.writeData(Data(#"{"mame:outrun":{"genre":"Racing"}}"#.utf8), to: url, options: [])
        let store = GameInfoOverridesStore(paths: .fixture, fileURL: url, fs: fs)
        XCTAssertEqual(store.overrides(for: "mame:outrun"), GameInfoOverrides(genre: "Racing"))
    }

    func testTitlesPersistAndReload() {
        let url = tempURL()
        let store = GameInfoOverridesStore(paths: .fixture, fileURL: url, fs: fs)
        let titles = GameInfoOverrides(customTitle: "Zelda", sortTitle: "Legend of Zelda, The")
        store.set(titles, for: "mame:zelda")

        XCTAssertEqual(GameInfoOverridesStore(paths: .fixture, fileURL: url, fs: fs).overrides(for: "mame:zelda"), titles)
    }

    // MARK: - Resolution

    func testNoOverridesShowAndSortByOwnTitle() {
        let plain = game("OutRun").applying(GameInfoOverrides())
        XCTAssertEqual(plain.displayTitle, "OutRun")
        XCTAssertEqual(plain.sortTitle, "OutRun")
        XCTAssertFalse(plain.hasCustomTitleOrder)
    }

    func testCustomTitleShowsAndSortsButKeepsOwnTitleForLookups() {
        let renamed = game("Biohazard").applying(GameInfoOverrides(customTitle: "Resident Evil"))
        XCTAssertEqual(renamed.displayTitle, "Resident Evil")
        XCTAssertEqual(renamed.sortTitle, "Resident Evil")
        XCTAssertEqual(renamed.title, "Biohazard")
        XCTAssertTrue(renamed.hasCustomTitleOrder)
    }

    func testSortTitleOverridesSortOnly() {
        let sorted = game("The Legend of Zelda").applying(GameInfoOverrides(sortTitle: "Legend of Zelda, The"))
        XCTAssertEqual(sorted.displayTitle, "The Legend of Zelda")
        XCTAssertEqual(sorted.sortTitle, "Legend of Zelda, The")
    }

    func testBlankTitlesFallBack() {
        let blank = game("OutRun").applying(GameInfoOverrides(customTitle: "  ", sortTitle: "\n"))
        XCTAssertEqual(blank.displayTitle, "OutRun")
        XCTAssertEqual(blank.sortTitle, "OutRun")
        XCTAssertFalse(blank.hasCustomTitleOrder)
    }

    func testTitlesSurviveFillingAndOtherOverrides() {
        let layered = game("Biohazard")
            .applying(GameInfoOverrides(customTitle: "Resident Evil", sortTitle: "Evil", year: "1996", controllerKinds: [.gamepad]))
            .filling(from: GameMetadata(publisher: "Capcom"))
        XCTAssertEqual(layered.displayTitle, "Resident Evil")
        XCTAssertEqual(layered.sortTitle, "Evil")
        XCTAssertEqual(layered.year, "1996")
    }

    func testGetInfoTextNormalisesTitles() {
        XCTAssertNil(GameInfoText.customTitleOverride(fromText: "   ", ownTitle: "OutRun"))
        XCTAssertNil(GameInfoText.customTitleOverride(fromText: " OutRun ", ownTitle: "OutRun"))
        XCTAssertEqual(GameInfoText.customTitleOverride(fromText: " Out Run ", ownTitle: "OutRun"), "Out Run")

        XCTAssertNil(GameInfoText.sortTitleOverride(fromText: "", displayTitle: "The Ninja"))
        XCTAssertNil(GameInfoText.sortTitleOverride(fromText: "The Ninja", displayTitle: "The Ninja"))
        XCTAssertEqual(GameInfoText.sortTitleOverride(fromText: "Ninja, The ", displayTitle: "The Ninja"), "Ninja, The")
    }

    // MARK: - Order

    func testOrderIsCaseInsensitiveAndNumberAware() {
        let games = [game("street fighter 10"), game("Street Fighter 2"), game("Alpha")]
        XCTAssertEqual(GameTitleOrder.sorted(games).map(\.title), ["Alpha", "Street Fighter 2", "street fighter 10"])
    }

    func testPlacingRetitledMatchesAFullSort() {
        let base = ["Alpha", "Bravo", "Charlie", "Delta", "Echo"].map { game($0) }
        let layered = [
            base[0].applying(GameInfoOverrides(sortTitle: "Zulu")),
            base[1],
            base[2].applying(GameInfoOverrides(customTitle: "Aardvark")),
            base[3],
            base[4].applying(GameInfoOverrides(sortTitle: "Coda")),
        ]
        let placed = GameTitleOrder.placingRetitled(layered)
        XCTAssertEqual(placed.map(\.displayTitle), ["Aardvark", "Bravo", "Echo", "Delta", "Alpha"])
        XCTAssertEqual(placed, layered.sorted(by: GameTitleOrder.areInIncreasingOrder))
    }

    func testLibraryReordersLiveWhenTitlesChange() {
        let fs = FakeFS()
        let dir = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: dir.appendingPathComponent("Support"), cacheDirectory: dir.appendingPathComponent("Caches"))
        let repository = try! SQLiteLibraryRepository(clock: DateClockImpl())
        repository.replaceAll(with: [game("Alpha"), game("Bravo"), game("The Charlie")], scanRevision: GameLibrary.scanRevision)
        let overrides = GameInfoOverridesStore(paths: paths, fs: fs)
        let library = GameLibrary(
            providers: [],
            favorites: FavoriteStore(paths: paths, fs: fs),
            infoOverrides: overrides,
            repository: repository,
            fs: fs
        )
        var notified = 0
        library.addObserver { notified += 1 }
        XCTAssertEqual(library.entries.map(\.displayTitle), ["Alpha", "Bravo", "The Charlie"])

        overrides.set(GameInfoOverrides(customTitle: "Zulu"), for: game("Alpha").id)
        XCTAssertEqual(library.entries.map(\.displayTitle), ["Bravo", "The Charlie", "Zulu"])
        XCTAssertEqual(notified, 1)

        overrides.set(GameInfoOverrides(sortTitle: "Charlie, The"), for: game("The Charlie").id)
        XCTAssertEqual(library.entries.map(\.displayTitle), ["Bravo", "The Charlie", "Zulu"])
        overrides.set(GameInfoOverrides(sortTitle: "Able"), for: game("The Charlie").id)
        XCTAssertEqual(library.entries.map(\.displayTitle), ["The Charlie", "Bravo", "Zulu"])

        // Clearing restores the own title and its place.
        overrides.set(GameInfoOverrides(), for: game("Alpha").id)
        XCTAssertEqual(library.entries.map(\.displayTitle), ["The Charlie", "Alpha", "Bravo"])
        XCTAssertEqual(repository.load()?.map(\.title), ["Alpha", "Bravo", "The Charlie"], "titles never reach the stored library")
    }

    // MARK: - Search

    func testSearchFindsCustomTitleAndOwnTitle() {
        let renamed = game("Biohazard").applying(GameInfoOverrides(customTitle: "Resident Evil"))
        let games = [renamed, game("Evil Zone")]

        XCTAssertEqual(GameSearch.results(in: games, query: "resident", limit: 8).map(\.id), [renamed.id])
        XCTAssertEqual(GameSearch.results(in: games, query: "biohazard", limit: 8).map(\.id), [renamed.id])
        // "evil" starts a later word in "Resident Evil" but the title of "Evil Zone".
        XCTAssertEqual(GameSearch.results(in: games, query: "evil", limit: 8).map(\.displayTitle), ["Evil Zone", "Resident Evil"])
        XCTAssertTrue(LibrarySearchQuery("resident", platformsIn: games).matches(renamed))
        XCTAssertFalse(LibrarySearchQuery("legend", platformsIn: games).matches(renamed))
    }

    func testSortTitleIsNotSearched() {
        let sorted = game("The Ninja").applying(GameInfoOverrides(sortTitle: "Ninja, The"))
        XCTAssertFalse(LibrarySearchQuery("ninja, the", platformsIn: [sorted]).matches(sorted))
    }
}
