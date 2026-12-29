import XCTest
@testable import OmniEmu

final class ArtworkFetcherSaveTests: XCTestCase {
    private let paths = AppPaths(
        supportDirectory: URL(fileURLWithPath: "/memfs/Support", isDirectory: true),
        cacheDirectory: URL(fileURLWithPath: "/memfs/Cache", isDirectory: true)
    )

    private func game(emulatorID: String, shortName: String) -> GameDefinition {
        GameDefinition(
            shortName: shortName,
            title: shortName,
            year: nil,
            publisher: nil,
            systemKey: "\(emulatorID):test",
            systemTitle: "Test",
            emulatorID: emulatorID,
            mediaURL: URL(fileURLWithPath: "/roms/game.bin")
        )
    }

    /// Regression: RetroArch short names are "<console>/<label>", so the
    /// thumbnail sits one directory below artwork/<emulator>. Only the
    /// emulator directory was created, the write failed, and the thumbnail
    /// was downloaded again on every scan without ever being shown.
    func testSaveCreatesNestedDirectoryAndResolverFindsTheFile() async {
        let fs = StrictMemoryFS(requiresParentDirectories: true)
        let resolver = ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)
        let fetcher = ArtworkFetcher(agents: [], http: StubHTTPClient(), resolver: resolver, paths: paths, fs: fs)
        let retroArchGame = game(emulatorID: "retroarch", shortName: "snes/Super Mario World")

        // The miss is cached, as it is during a real scan before download.
        XCTAssertNil(resolver.url(emulatorID: "retroarch", shortName: retroArchGame.shortName))

        let saved = await fetcher.save(Data([0x89, 0x50, 0x4E, 0x47]), for: retroArchGame)

        XCTAssertTrue(saved, "the nested destination directory must be created before writing")
        let expected = "/memfs/Support/artwork/retroarch/snes/Super Mario World.png"
        XCTAssertNotNil(fs.data(atPath: expected))
        XCTAssertEqual(
            resolver.url(emulatorID: "retroarch", shortName: retroArchGame.shortName)?.path,
            expected,
            "the resolver must probe the path the fetcher saved to, and see it without a relaunch"
        )
    }

    func testSaveOfFlatShortNameStillLandsInEmulatorDirectory() async {
        let fs = StrictMemoryFS(requiresParentDirectories: true)
        let fetcher = ArtworkFetcher(agents: [], http: StubHTTPClient(), resolver: nil, paths: paths, fs: fs)

        let saved = await fetcher.save(Data([1]), for: game(emulatorID: "mame", shortName: "pacman"))

        XCTAssertTrue(saved)
        XCTAssertNotNil(fs.data(atPath: "/memfs/Support/artwork/mame/pacman.png"))
    }

    /// A clone asked with its parent as fallback caches under a different
    /// key than a plain lookup; saving must invalidate that entry too.
    func testSaveInvalidatesLookupThatCarriedAParentFallback() async {
        let fs = StrictMemoryFS(requiresParentDirectories: true)
        let resolver = ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)
        let fetcher = ArtworkFetcher(agents: [], http: StubHTTPClient(), resolver: resolver, paths: paths, fs: fs)

        XCTAssertNil(resolver.url(emulatorID: "mame", shortName: "puckman", parentShortName: "pacman"))

        _ = await fetcher.save(Data([1]), for: game(emulatorID: "mame", shortName: "puckman"))

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "puckman", parentShortName: "pacman")?.path,
            "/memfs/Support/artwork/mame/puckman.png"
        )
    }
}
