import XCTest
@testable import mamer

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

        func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
            lightGunFlags.append(lightGuns)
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
        let root = URL(fileURLWithPath: "/mamer-tests", isDirectory: true)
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
        var reasons: [String] = []
        service.onLaunchBlocked = { reason, _ in reasons.append(reason) }
        service.onWillLaunch = { _, _ in XCTFail("must not start") }

        XCTAssertFalse(service.launch(game(isLightGun: false), lightGuns: false, context: .desktop))
        XCTAssertEqual(reasons, ["Downloading"])
        XCTAssertEqual(launcher.lightGunFlags, [])
    }
}
