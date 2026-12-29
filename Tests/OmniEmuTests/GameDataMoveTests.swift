import XCTest
@testable import OmniEmu

/// What was saved for a game follows it to another emulator.
@MainActor
final class GameDataMoveTests: XCTestCase {
    private let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/support"), cacheDirectory: URL(fileURLWithPath: "/cache"))
    private let fs = FakeFS()
    private let inPlayer = GameDefinition.fixture(shortName: "psx/Tekken 2 (USA)", emulatorID: BackendID.libretro, consoleKey: "psx")
    private let oldID = "duckstation:Tekken 2 (USA)"

    func testMovesFollowBothWays() {
        XCTAssertTrue(GameDataMoves.into([inPlayer]).contains { $0.from.id == oldID && $0.to.id == inPlayer.id })
        let inDuckStation = GameDefinition.fixture(shortName: "Tekken 2 (USA)", emulatorID: BackendID.duckStation, consoleKey: "psx")
        XCTAssertTrue(GameDataMoves.into([inDuckStation]).contains { $0.from.id == inPlayer.id && $0.to.id == oldID })
        XCTAssertFalse(
            GameDataMoves.into([inPlayer, inDuckStation]).contains { [oldID, inPlayer.id].contains($0.from.id) },
            "both still listed"
        )
    }

    func testStoresCarryMatchesFavoritesAndLayouts() {
        let moves = GameDataMoves.into([inPlayer])
        let info = GameInfoOverridesStore(paths: paths, fs: fs)
        info.set(GameInfoOverrides(matchName: "Tekken 2"), for: oldID)
        let favorites = FavoriteStore(paths: paths, fs: fs)
        favorites.toggle(oldID)
        let layouts = PadLayoutStore(paths: paths, fs: fs)
        layouts.setMultitap(.on, for: .game(id: oldID, consoleKey: "psx"))

        for store in [info, favorites, layouts] as [GameDataCarrying] { store.carry(moves) }

        XCTAssertEqual(info.overrides(for: inPlayer.id).matchName, "Tekken 2")
        XCTAssertTrue(info.overrides(for: oldID).isEmpty)
        XCTAssertEqual(favorites.names, [inPlayer.id])
        XCTAssertEqual(layouts.multitap(for: .game(id: inPlayer.id, consoleKey: "psx")), .on)
        XCTAssertEqual(GameInfoOverridesStore(paths: paths, fs: fs).overrides(for: inPlayer.id).matchName, "Tekken 2", "saved")
    }

    func testArcadeSetsKeepTheirDataOnTheWayToTheBuiltInPlayer() {
        let inMAME = GameDefinition.fixture(shortName: "hotd", emulatorID: BackendID.mame, consoleKey: "arcade")
        let builtIn = GameDefinition.fixture(shortName: "arcade/hotd", emulatorID: BackendID.libretro, consoleKey: "arcade")
        let favorites = FavoriteStore(paths: paths, fs: fs)
        favorites.toggle(inMAME.id)
        favorites.carry(GameDataMoves.into([builtIn]))
        XCTAssertEqual(favorites.names, [builtIn.id])
        favorites.carry(GameDataMoves.into([inMAME]))
        XCTAssertEqual(favorites.names, [inMAME.id], "and back")
    }

    func testAGamesOwnDataIsKept() {
        let info = GameInfoOverridesStore(paths: paths, fs: fs)
        info.set(GameInfoOverrides(matchName: "old"), for: oldID)
        info.set(GameInfoOverrides(matchName: "new"), for: inPlayer.id)
        info.carry(GameDataMoves.into([inPlayer]))
        XCTAssertEqual(info.overrides(for: inPlayer.id).matchName, "new")
        XCTAssertEqual(info.overrides(for: oldID).matchName, "old")
    }

    func testArtworkMoves() throws {
        let store = ArtworkFileStore(directory: URL(fileURLWithPath: "/art"), fs: fs)
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        try store.write(png, emulatorID: BackendID.duckStation, shortName: "Tekken 2 (USA)")
        let move = try XCTUnwrap(GameDataMoves.into([inPlayer]).first { $0.from.id == oldID })

        XCTAssertTrue(store.carry(move))
        XCTAssertEqual(store.existing(emulatorID: BackendID.libretro, shortName: inPlayer.shortName).count, 1)
        XCTAssertEqual(store.existing(emulatorID: BackendID.duckStation, shortName: "Tekken 2 (USA)"), [])
        XCTAssertFalse(store.carry(move), "nothing left")
    }
}
