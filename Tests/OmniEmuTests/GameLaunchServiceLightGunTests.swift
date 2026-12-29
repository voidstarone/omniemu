import XCTest
@testable import OmniEmu

/// Light-gun games start with guns on from every screen; other games only
/// when the caller asks.
@MainActor
final class GameLaunchServiceLightGunTests: XCTestCase {
    private final class RecordingLauncher: LaunchReadinessChecking {
        var problem: String?
        func launchProblem(for game: GameDefinition) -> String? { problem }
        var isRunning = false
        var launchedPID: Int32?
        var onTermination: (() -> Void)?
        private(set) var lightGunFlags: [Bool] = []
        private(set) var files: [String] = []

        func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
            lightGunFlags.append(lightGuns)
            files.append(game.mediaURL.path)
            return true
        }

        func terminate() {}
    }

    private final class FakeProvider: EmulatorProvider {
        let id = "fake"
        let displayName = "Fake"
        let launcher: GameLauncher
        init(launcher: GameLauncher) { self.launcher = launcher }
        func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) { completion([]) }
    }

    private func library(_ launcher: GameLauncher) -> GameLibrary {
        let fs = FakeFS()
        let root = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(
            supportDirectory: root.appendingPathComponent("Support", isDirectory: true),
            cacheDirectory: root.appendingPathComponent("Caches", isDirectory: true)
        )
        return GameLibrary(
            providers: [FakeProvider(launcher: launcher)],
            favorites: FavoriteStore(paths: paths, fs: fs),
            infoOverrides: GameInfoOverridesStore(paths: paths, fs: fs),
            repository: JSONLibraryRepository(fileURL: paths.legacyLibraryCache, fs: fs),
            fs: fs
        )
    }

    private func game(isLightGun: Bool) -> GameDefinition {
        GameDefinition(
            shortName: "game", title: "Game", year: nil, publisher: nil,
            systemKey: "fake:test", systemTitle: "Test", emulatorID: "fake",
            mediaURL: URL(fileURLWithPath: "/roms/game.chd"), isLightGun: isLightGun
        )
    }

    private func flagPassed(isLightGun: Bool, requested: Bool, context: GameLaunchService.Context) -> [Bool] {
        let launcher = RecordingLauncher()
        let service = GameLaunchService(library: library(launcher))
        XCTAssertTrue(service.launch(game(isLightGun: isLightGun), lightGuns: requested, context: context))
        return launcher.lightGunFlags
    }

    func testLightGunGameStartsWithGunsFromDesktop() {
        XCTAssertEqual(flagPassed(isLightGun: true, requested: false, context: .desktop), [true])
    }

    func testOtherGameStartsWithoutGunsFromDesktop() {
        XCTAssertEqual(flagPassed(isLightGun: false, requested: false, context: .desktop), [false])
    }

    func testCabinetRequestStillAppliesToEveryGame() {
        XCTAssertEqual(flagPassed(isLightGun: false, requested: true, context: .cabinet), [true])
    }

    func testUnreadyLauncherBlocksTheLaunchWithItsReason() {
        let launcher = RecordingLauncher()
        launcher.problem = "Downloading"
        let service = GameLaunchService(library: library(launcher))
        var reasons: [LaunchProblem] = []
        service.onLaunchBlocked = { reason, _ in reasons.append(reason) }
        service.onWillLaunch = { _, _ in XCTFail("must not start") }

        XCTAssertFalse(service.launch(game(isLightGun: false), lightGuns: false, context: .desktop))
        XCTAssertEqual(reasons.map(\.message), ["Downloading"])
        XCTAssertEqual(reasons.first?.consoleKey, game(isLightGun: false).consoleKey, "to choose another emulator for")
        XCTAssertEqual(launcher.lightGunFlags, [])
    }

    // MARK: - Games copied to this Mac first

    private final class LocalGames: LocalGameStoring {
        var waiting: [CheckedContinuation<Void, Never>] = []
        var error: Error?
        private(set) var ended: [String] = []

        func localGame(for game: GameDefinition, progress: @escaping @MainActor (LocalCopyProgress) -> Void) async throws -> GameDefinition {
            progress(LocalCopyProgress(copied: 1, total: 2))
            await withCheckedContinuation { waiting.append($0) }
            try Task.checkCancellation()
            if let error { throw error }
            return game.loading(from: URL(fileURLWithPath: "/local/game.chd"))
        }
        func gameEnded(_ game: GameDefinition) { ended.append(game.mediaURL.path) }
    }

    private func settle() async { for _ in 0..<20 { await Task.yield() } }

    func testCopiedGameStartsFromTheCopyOnceItIsThere() async {
        let launcher = RecordingLauncher()
        let copies = LocalGames()
        let service = GameLaunchService(library: library(launcher), localGames: copies) { _ in true }
        var progress: [Double?] = []
        var began: [String] = []
        var starts = 0
        service.onPreparing = { progress.append($2?.fraction) }
        service.onWillLaunch = { game, _ in began.append(game.mediaURL.path) }

        XCTAssertTrue(service.launch(game(isLightGun: true), lightGuns: false, context: .cabinet) { starts += 1 })
        await settle()
        XCTAssertFalse(service.launch(game(isLightGun: true), lightGuns: false, context: .cabinet), "already on its way")
        XCTAssertEqual(launcher.files, [])
        XCTAssertEqual(starts, 0)
        XCTAssertTrue(service.isBusy)

        copies.waiting.forEach { $0.resume() }
        await settle()
        XCTAssertEqual(launcher.files, ["/local/game.chd"])
        XCTAssertEqual(launcher.lightGunFlags, [true])
        XCTAssertEqual(began, ["/roms/game.chd"], "the rest of OmniEmu knows the game by its own file")
        XCTAssertEqual(progress, [0.5, nil])
        XCTAssertEqual(starts, 1)
        launcher.onTermination?()
        XCTAssertEqual(copies.ended, ["/roms/game.chd"])
    }

    func testCancelledOrFailedCopyStartsNothing() async {
        let launcher = RecordingLauncher()
        let copies = LocalGames()
        let service = GameLaunchService(library: library(launcher), localGames: copies) { _ in true }
        var reasons: [LaunchProblem] = []
        service.onLaunchBlocked = { reason, _ in reasons.append(reason) }
        service.launch(game(isLightGun: false), lightGuns: false, context: .desktop)
        await settle()
        service.cancelPreparation()
        copies.waiting.forEach { $0.resume() }
        copies.waiting = []
        await settle()
        XCTAssertEqual(reasons, [])

        let problem = LocalGameError.failed(title: "Game", reason: "gone")
        copies.error = problem
        service.launch(game(isLightGun: false), lightGuns: false, context: .desktop)
        await settle()
        copies.waiting.forEach { $0.resume() }
        await settle()
        XCTAssertEqual(reasons.map(\.message), [problem.localizedDescription])
        XCTAssertEqual(launcher.files, [])
        XCTAssertFalse(service.isBusy)
    }
}
