import XCTest
@testable import OmniEmu

final class SingleListingTests: XCTestCase {
    private func game(
        _ name: String, _ emulator: String, _ path: String, console: String = "psx", isManual: Bool = false
    ) -> GameDefinition {
        var game = GameDefinition.fixture(shortName: name, emulatorID: emulator, mediaPath: path, consoleKey: console)
        game.isManual = isManual
        return game
    }

    private func listed(_ games: [GameDefinition]) -> SingleListing.Result {
        SingleListing.of(games) { ["psx": BackendID.libretro, "arcade": BackendID.libretro][$0] }
    }

    func testAFileListsUnderTheEmulatorThatRunsItsConsole() {
        let other = game("Tekken", BackendID.retroArch, "/d/Tekken.chd")
        let builtIn = game("psx/Tekken", BackendID.libretro, "/d/Tekken.chd")
        let result = listed([other, builtIn])
        XCTAssertEqual(result.games, [builtIn])
        XCTAssertEqual(result.moves.map(\.from.id), [other.id])
        XCTAssertEqual(result.moves.map(\.to.id), [builtIn.id])
    }

    func testRetroArchsNamesForFilesInArchivesAreTheArchive() {
        let other = game("Tekken", BackendID.retroArch, "/d/Tekken.zip#Tekken.bin")
        let builtIn = game("psx/Tekken", BackendID.libretro, "/d/Tekken.zip")
        XCTAssertEqual(listed([other, builtIn]).games, [builtIn])
    }

    func testAManuallyAddedGameKeepsItsEmulator() {
        let manual = game("Tekken", BackendID.duckStation, "/d/Tekken.chd", isManual: true)
        let builtIn = game("psx/Tekken", BackendID.libretro, "/d/Tekken.chd")
        let result = listed([manual, builtIn])
        XCTAssertEqual(result.games, [manual])
        XCTAssertEqual(result.moves, [])
    }

    func testOtherFilesAndConsolesStay() {
        let games = [
            game("Ridge Racer", BackendID.retroArch, "/d/Ridge Racer.chd"),
            game("psx/Tekken", BackendID.libretro, "/d/Tekken.chd"),
            game("a", BackendID.retroArch, "/d/Tekken.chd", console: "saturn"),
        ]
        XCTAssertEqual(listed(games).games, games)
    }
}
