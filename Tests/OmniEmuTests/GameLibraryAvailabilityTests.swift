import XCTest
@testable import OmniEmu

/// Games on disconnected volumes stay listed from the persisted cache,
/// marked unavailable (greyed, unlaunchable) until a mounted scan replaces
/// them with fresh provider results.
@MainActor
final class GameLibraryAvailabilityTests: XCTestCase {
    private final class NoopLauncher: GameLauncher {
        var isRunning = false
        var launchedPID: Int32?
        var onTermination: (() -> Void)?
        func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool { false }
        func terminate() {}
    }

    /// Returns one fixed game list; set `games` before calling scan().
    private final class FakeProvider: EmulatorProvider {
        let id = "fake"
        let displayName = "Fake"
        let launcher: GameLauncher = NoopLauncher()
        var games: [GameDefinition] = []
        var loadCount = 0
        func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
            loadCount += 1
            completion(games)
        }
    }

    private let missingRoot = "/Volumes/omniemu-test-missing"

    private func game(_ name: String, emulatorID: String = "fake", mediaPath: String) -> GameDefinition {
        .fixture(
            shortName: name,
            emulatorID: emulatorID,
            systemKey: "\(emulatorID):test",
            systemTitle: "Test",
            mediaPath: mediaPath
        )
    }

    private func makeLibrary(cached: [GameDefinition], provider: FakeProvider) -> (GameLibrary, AppPaths) {
        // In-memory filesystem: nothing is left behind on disk, and the
        // mounted-volume set is empty instead of the real machine's.
        let fs = FakeFS()
        let dir = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(
            supportDirectory: dir.appendingPathComponent("Support", isDirectory: true),
            cacheDirectory: dir.appendingPathComponent("Caches", isDirectory: true)
        )
        try? fs.createDirectory(at: paths.cacheDirectory, withIntermediateDirectories: true)
        let repository = JSONLibraryRepository(fileURL: paths.legacyLibraryCache, fs: fs)
        if !cached.isEmpty {
            repository.replaceAll(with: cached, scanRevision: GameLibrary.scanRevision)
        }
        let favorites = FavoriteStore(paths: paths, fs: fs)
        let overrides = GameInfoOverridesStore(paths: paths, fs: fs)
        let library = GameLibrary(
            providers: [provider],
            favorites: favorites,
            infoOverrides: overrides,
            repository: repository,
            fs: fs
        )
        return (library, paths)
    }

    // MARK: - markAvailability

    func testMarkAvailabilityFlagsUnmountedVolumePaths() {
        let entries = [
            game("local", mediaPath: "/Users/omniemu/roms/local.zip"),
            game("mounted", mediaPath: "/Volumes/media/roms/a.zip"),
            game("missing", mediaPath: "\(missingRoot)/roms/b.zip"),
        ]
        let marked = GameLibrary.markAvailability(entries, mountedRoots: ["/Volumes/media"])
        XCTAssertEqual(marked.map(\.available), [true, true, false])
    }

    // MARK: - Cached entries load greyed

    func testCachedEntriesMarkUnavailableAtLoad() {
        let provider = FakeProvider()
        let (library, _) = makeLibrary(cached: [
            game("offline", mediaPath: "\(missingRoot)/roms/offline.zip"),
        ], provider: provider)

        XCTAssertEqual(library.entries.count, 1)
        XCTAssertEqual(library.entries[0].available, false)
    }

    // MARK: - Scan keeps stale offline entries

    func testScanKeepsOfflineCachedEntriesAsUnavailable() {
        let provider = FakeProvider()
        let offline = game("offline", mediaPath: "\(missingRoot)/roms/offline.zip")
        let fresh = game("fresh", mediaPath: "/Users/omniemu/roms/fresh.zip")
        let (library, _) = makeLibrary(cached: [offline], provider: provider)
        provider.games = [fresh]

        library.scan()

        XCTAssertEqual(library.entries.map(\.shortName).sorted(), ["fresh", "offline"])
        XCTAssertTrue(library.entries.first { $0.shortName == "offline" }?.available == false)
        XCTAssertTrue(library.entries.first { $0.shortName == "fresh" }?.available == true)
    }

    func testScanReplacesStaleEntryWhenVolumeReturns() {
        let provider = FakeProvider()
        let cached = game("returned", mediaPath: "\(missingRoot)/roms/returned.zip")
        let (library, _) = makeLibrary(cached: [cached], provider: provider)
        // The volume is back: the provider returns the same id from the
        // mounted path, so the fresh (available) result replaces the stale
        // cached copy instead of lingering greyed.
        let mounted = game("returned", mediaPath: "/Users/omniemu/roms/returned.zip")
        provider.games = [mounted]

        library.scan()

        XCTAssertEqual(library.entries.count, 1)
        XCTAssertTrue(library.entries[0].available)
        XCTAssertEqual(library.entries[0].mediaURL.path, "/Users/omniemu/roms/returned.zip")
    }
}
