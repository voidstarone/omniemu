import XCTest
@testable import OmniEmu

@MainActor
final class GameRemovalTests: XCTestCase {
    // MARK: - Files

    private func url(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: false) }

    private func disc(_ path: String) -> GameDefinition {
        .fixture(shortName: "ico", emulatorID: BackendID.pcsx2, mediaPath: path, consoleKey: "ps2")
    }

    private func deletion(of game: GameDefinition, needed: [String] = [], on fs: FakeFS) throws -> GameFileDeletion {
        try GameFileDeleterImpl(files: fs).deletion(of: game, needed: needed.map(url))
    }

    func testTheTracksGoWithTheCueSheetButSavesAndNeighboursStay() throws {
        let fs = FakeFS()
        fs.write("/games/Ico.cue", "FILE \"Ico (Track 1).bin\" BINARY")
        fs.write("/games/Ico (Track 1).bin", "12345")
        fs.write("/games/Ico.srm", "save")
        fs.write("/games/Jak.iso", "other")
        let deletion = try deletion(of: disc("/games/Ico.cue"), on: fs)
        XCTAssertTrue(deletion.goesToTrash)
        try GameFileDeleterImpl(files: fs).delete(deletion)
        XCTAssertEqual(fs.paths(below: url("/games")), ["Ico.srm", "Jak.iso"])
        XCTAssertEqual(Set(fs.trashed), ["/games/Ico.cue", "/games/Ico (Track 1).bin"])
    }

    func testAGameFolderGoesWhole() throws {
        let fs = FakeFS()
        fs.addDir("/games")
        fs.addDir("/games/BCES1")
        fs.addDir("/games/BCES1/USRDIR")
        fs.write("/games/BCES1/USRDIR/EBOOT.BIN", "1234")
        let deletion = try deletion(of: disc("/games/BCES1"), on: fs)
        XCTAssertEqual(deletion.items.map(\.path), ["/games/BCES1"])
        XCTAssertEqual(deletion.size, 4)
    }

    func testEveryCopyOfAGroupedGameGoes() throws {
        let fs = FakeFS()
        fs.write("/games/Ico (EU).iso", "1")
        fs.write("/games/Ico (US).iso", "1")
        let game = try XCTUnwrap(GameGrouping.grouped(["EU", "US"].map {
            .fixture(shortName: "Ico (\($0))", emulatorID: BackendID.pcsx2, mediaPath: "/games/Ico (\($0)).iso", consoleKey: "ps2")
        }).first)
        XCTAssertEqual(try deletion(of: game, on: fs).items.count, 2)
    }

    func testAnArchiveOtherGamesAreInIsKept() throws {
        let fs = FakeFS()
        fs.write("/games/all.zip", "1")
        let deletion = try deletion(of: disc("/games/all.zip#a.nes"), needed: ["/games/all.zip#b.nes"], on: fs)
        XCTAssertEqual(deletion.items, [])
        XCTAssertEqual(deletion.kept.map(\.path), ["/games/all.zip"])
    }

    func testAFileThatIsGoneIsNoProblemButAMissingFolderIs() throws {
        let fs = FakeFS()
        fs.addDir("/games")
        XCTAssertEqual(try deletion(of: disc("/games/Ico.iso"), on: fs).items, [])
        XCTAssertThrowsError(try deletion(of: disc("/unplugged/Ico.iso"), on: fs))
    }

    // MARK: - Library

    private final class Launcher: GameLauncher {
        var isRunning = false
        var launchedPID: Int32?
        var onTermination: (() -> Void)?
        func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool { false }
        func terminate() {}
    }

    private final class Provider: EmulatorProvider {
        let id = BackendID.pcsx2
        let displayName = "PCSX2"
        let launcher: GameLauncher = Launcher()
        var games: [GameDefinition] = []
        var holdsBack = false
        private(set) var finish: (@MainActor ([GameDefinition]) -> Void)?
        func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
            if holdsBack { finish = completion } else { completion(games) }
        }
    }

    private func makeLibrary(_ provider: Provider, fs: FakeFS) -> GameLibrary {
        GameLibrary(
            providers: [provider], favorites: FavoriteStore(paths: .fixture, fs: fs),
            infoOverrides: GameInfoOverridesStore(paths: .fixture, fs: fs),
            removedGames: RemovedGameStore(paths: .fixture, fs: fs),
            repository: JSONLibraryRepository(fileURL: AppPaths.fixture.legacyLibraryCache, fs: fs), fs: fs
        )
    }

    private let ico = GameDefinition.fixture(shortName: "ico", emulatorID: BackendID.pcsx2, mediaPath: "/games/Ico.iso", consoleKey: "ps2")
    private let jak = GameDefinition.fixture(shortName: "jak", emulatorID: BackendID.pcsx2, mediaPath: "/games/Jak.iso", consoleKey: "ps2")

    func testARemovedGameStaysAwayUntilRestored() {
        let fs = FakeFS(), provider = Provider()
        provider.games = [ico, jak]
        let library = makeLibrary(provider, fs: fs)
        library.scan()
        library.remove(ico, filesAreGone: false)
        XCTAssertEqual(library.entries.map(\.shortName), ["jak"])

        let relaunched = makeLibrary(provider, fs: fs)
        XCTAssertEqual(relaunched.entries.map(\.shortName), ["jak"])
        relaunched.scan()
        XCTAssertEqual(relaunched.entries.map(\.shortName), ["jak"])
        relaunched.restoreRemovedGames()
        XCTAssertEqual(relaunched.entries.map(\.shortName), ["ico", "jak"])
        XCTAssertFalse(relaunched.hasRemovedGames)
    }

    func testARunningScanDoesNotBringARemovedGameBack() {
        let provider = Provider()
        provider.games = [ico, jak]
        let library = makeLibrary(provider, fs: FakeFS())
        library.scan()
        provider.holdsBack = true
        library.scan()
        library.remove(ico, filesAreGone: false)
        provider.finish?([ico, jak])
        XCTAssertEqual(library.entries.map(\.shortName), ["jak"])
    }

    func testAGameAddedAgainLists() {
        let provider = Provider()
        provider.games = [ico]
        let library = makeLibrary(provider, fs: FakeFS())
        library.scan()
        library.remove(ico, filesAreGone: false)
        library.welcomeBack([ico.mediaURL])
        library.scan()
        XCTAssertEqual(library.entries.map(\.shortName), ["ico"])
    }

    // MARK: - Asking

    private final class Prompts: GameRemovalPrompting {
        var choice: GameRemovalChoice?
        var confirms = false
        private(set) var confirmations = 0
        private(set) var kept: [URL] = []
        private(set) var failures = 0
        func chooseRemoval(of game: GameDefinition, canDeleteFiles: Bool) -> GameRemovalChoice? { choice }
        func confirmPermanentDeletion(of game: GameDefinition, _ deletion: GameFileDeletion) -> Bool {
            confirmations += 1
            return confirms
        }
        func reportKept(_ files: [URL]) { kept = files }
        func reportFailure(of game: GameDefinition, _ error: Error) { failures += 1 }
    }

    private func setUpRemoval() -> (FakeFS, GameLibrary, Prompts, GameRemovalCoordinator) {
        let fs = FakeFS(), provider = Provider(), prompts = Prompts()
        fs.addDir("/games")
        fs.write("/games/Ico.iso", "1")
        fs.write("/games/Jak.iso", "1")
        provider.games = [ico, jak]
        let library = makeLibrary(provider, fs: fs)
        library.scan()
        return (fs, library, prompts, GameRemovalCoordinator(library: library, deleter: GameFileDeleterImpl(files: fs), prompts: prompts))
    }

    func testOnlyTheListingGoesUnlessTheFilesAreAskedFor() async {
        let (fs, library, prompts, remover) = setUpRemoval()
        remover.remove(ico)
        await remover.finish()
        XCTAssertEqual(library.entries.count, 2, "cancelled")
        prompts.choice = .listing
        remover.remove(ico)
        await remover.finish()
        XCTAssertEqual(library.entries.map(\.shortName), ["jak"])
        XCTAssertTrue(fs.fileExists(atPath: "/games/Ico.iso"))
    }

    func testDeletingForGoodIsConfirmedFirst() async {
        let (fs, library, prompts, remover) = setUpRemoval()
        fs.trashlessFolders = ["/games"]
        prompts.choice = .listingAndFiles
        remover.remove(ico)
        await remover.finish()
        XCTAssertEqual(prompts.confirmations, 1)
        XCTAssertTrue(fs.fileExists(atPath: "/games/Ico.iso"))
        XCTAssertEqual(library.entries.count, 2)

        prompts.confirms = true
        remover.remove(ico)
        await remover.finish()
        XCTAssertFalse(fs.fileExists(atPath: "/games/Ico.iso"))
        XCTAssertTrue(fs.fileExists(atPath: "/games/Jak.iso"))
        XCTAssertEqual(library.entries.map(\.shortName), ["jak"])
        XCTAssertFalse(library.hasRemovedGames)
    }

    func testAGameWhoseFilesCannotBeDeletedStays() async {
        let (fs, library, prompts, remover) = setUpRemoval()
        try? fs.removeItem(at: URL(fileURLWithPath: "/games", isDirectory: true))
        prompts.choice = .listingAndFiles
        remover.remove(ico)
        await remover.finish()
        XCTAssertEqual(prompts.failures, 1)
        XCTAssertEqual(library.entries.count, 2)
    }
}
