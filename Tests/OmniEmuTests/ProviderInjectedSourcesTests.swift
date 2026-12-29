import XCTest
@testable import OmniEmu

/// Provider regressions that need a scanner, disc reader and filesystem the
/// test controls: nothing here touches the real disk or home directory.
@MainActor
final class ProviderInjectedSourcesTests: XCTestCase {
    // MARK: - Fakes

    private final class StubScanner: MediaScanning {
        private let media: [ScannedMedia]

        init(paths: [String]) {
            media = paths.map {
                ScannedMedia(directory: MediaDirectoryConfig(path: "/roms"), url: URL(fileURLWithPath: $0, isDirectory: false))
            }
        }

        func scan(
            directories: [MediaDirectoryConfig],
            extensions: Set<String>,
            label: String,
            directoryKind: String,
            subfolders: SubfolderScan
        ) -> [ScannedMedia] {
            media
        }

        func scanFolders(directories: [MediaDirectoryConfig], label: String, subfolders: SubfolderScan, isGame: (URL) -> Bool) -> [ScannedMedia] {
            []
        }
    }

    private final class StubDiscReader: DiscMetadataReading {
        private let discSerial: String?
        private let title: String?

        init(serial: String? = nil, pbpTitle: String? = nil) {
            discSerial = serial
            title = pbpTitle
        }

        func serial(in url: URL) -> String? { discSerial }
        func pbpTitle(in url: URL) -> String? { title }
    }

    private func loadGames(from provider: EmulatorProvider) async -> [GameDefinition] {
        await withCheckedContinuation { continuation in
            provider.loadGames { games in
                continuation.resume(returning: games)
            }
        }
    }

    private func makePCSX2Provider(fs: StrictMemoryFS, mediaPaths: [String], serial: String?) -> PCSX2Provider {
        PCSX2Provider(
            config: EmulatorConfig(id: "pcsx2", displayName: "PCSX2", executable: "/fake/PCSX2.app/Contents/MacOS/PCSX2"),
            fs: fs,
            mediaScanner: StubScanner(paths: mediaPaths),
            metadataReader: StubDiscReader(serial: serial),
            gameIndex: GameIndexStore(candidates: [URL(fileURLWithPath: "/fake/GameIndex.yaml")], fs: fs),
            // Both writers run at init; keep them inside the fake filesystem.
            gunConfigWriter: PCSX2GunConfigWriter(iniURL: URL(fileURLWithPath: "/fake/inis/PCSX2.ini"), fileSystem: fs),
            controllerDBWriter: PCSX2ControllerDBWriter(
                databaseURL: URL(fileURLWithPath: "/fake/game_controller_db.txt"),
                bundledDatabaseURL: URL(fileURLWithPath: "/fake/bundled_controller_db.txt"),
                fileSystem: fs
            ),
            padConfigWriter: PCSX2PadConfigWriter(root: URL(fileURLWithPath: "/fake"), fileSystem: fs),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )
    }

    // MARK: - Light-gun detection uses the resolved title

    /// Regression: the catalog was asked about the file name, so an ISO
    /// named after its serial never matched even though the game index
    /// resolved its title to a light-gun game.
    func testPCSX2SerialNamedImageIsLightGunByIndexTitle() async throws {
        let fs = StrictMemoryFS()
        fs.seed("/fake/GameIndex.yaml", text: """
            SLUS-20645:
              name: "Time Crisis 3"
              region: "NTSC-U"
            SCUS-97328:
              name: "Gran Turismo 4"
              region: "NTSC-U"
            """)
        let lightGun = makePCSX2Provider(fs: fs, mediaPaths: ["/roms/SLUS-20645.iso"], serial: "SLUS-20645")
        let racer = makePCSX2Provider(fs: fs, mediaPaths: ["/roms/SCUS-97328.iso"], serial: "SCUS-97328")

        let gunGames = await loadGames(from: lightGun)
        let racingGames = await loadGames(from: racer)
        let gunGame = try XCTUnwrap(gunGames.first)
        let racingGame = try XCTUnwrap(racingGames.first)

        XCTAssertEqual(gunGame.title, "Time Crisis 3")
        XCTAssertTrue(gunGame.isLightGun, "the resolved title, not the serial file name, decides")
        XCTAssertEqual(racingGame.title, "Gran Turismo 4")
        XCTAssertFalse(racingGame.isLightGun)
    }

    func testPCSX2TitledImageIsStillLightGunByFileName() async throws {
        let provider = makePCSX2Provider(fs: StrictMemoryFS(), mediaPaths: ["/roms/Time Crisis 3 (USA).iso"], serial: nil)

        let games = await loadGames(from: provider)

        let game = try XCTUnwrap(games.first)
        XCTAssertTrue(game.isLightGun)
    }

    /// Same regression for DuckStation: a serial-named PBP carries its real
    /// name only in the archive header.
    func testDuckStationSerialNamedPBPIsLightGunByHeaderTitle() async throws {
        let fs = StrictMemoryFS()
        let provider = DuckStationProvider(
            config: EmulatorConfig(id: "duckstation", displayName: "DuckStation", executable: "/fake/DuckStation.app/Contents/MacOS/DuckStation"),
            fs: fs,
            mediaScanner: StubScanner(paths: ["/roms/SLUS-00481.pbp"]),
            metadataReader: StubDiscReader(pbpTitle: "Point Blank"),
            gameDB: DuckStationGameDB(candidates: [], files: fs),
            gunConfigurator: DuckStationGunConfigWriter(
                settingsDirectory: URL(fileURLWithPath: "/fake/duckstation"), fileSystem: fs
            ),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )

        let games = await loadGames(from: provider)

        let game = try XCTUnwrap(games.first)
        XCTAssertEqual(game.title, "Point Blank")
        XCTAssertEqual(game.serial, "SLUS-00481")
        XCTAssertTrue(game.isLightGun, "the PBP header title, not the serial file name, decides")
    }

    // MARK: - RetroArch playlists read through the injected filesystem

    private let playlistJSON = """
        {
          "version": "1.5",
          "items": [
            {
              "path": "/roms/snes/Super Mario World.sfc",
              "label": "Super Mario World",
              "core_path": "/cores/snes9x_libretro.dylib",
              "core_name": "Snes9x",
              "crc32": "B19ED489|crc",
              "db_name": "Nintendo - Super Nintendo Entertainment System.lpl"
            }
          ]
        }
        """

    /// Regression: `parse` read with `Data(contentsOf:)`, bypassing the
    /// filesystem the provider was given.
    func testRetroArchParseReadsThroughInjectedFileSystem() {
        let fs = StrictMemoryFS()
        let url = URL(fileURLWithPath: "/memfs/playlists/Nintendo - Super Nintendo Entertainment System.lpl")
        fs.seed(url.path, text: playlistJSON)

        let items = RetroArchProvider.parse(url, fs: fs)

        XCTAssertEqual(items.map(\.label), ["Super Mario World"])
        XCTAssertEqual(items.first?.corePath, "/cores/snes9x_libretro.dylib")
        XCTAssertEqual(RetroArchProvider.parse(URL(fileURLWithPath: "/memfs/playlists/missing.lpl"), fs: fs), [])
    }

    func testRetroArchProviderLoadsPlaylistFromInjectedFileSystem() async throws {
        let fs = StrictMemoryFS()
        let playlistPath = "/memfs/playlists/Nintendo - Super Nintendo Entertainment System.lpl"
        fs.seed(playlistPath, text: playlistJSON)
        let provider = RetroArchProvider(
            config: EmulatorConfig(id: "retroarch", displayName: "RetroArch", executable: "/fake/RetroArch.app/Contents/MacOS/RetroArch"),
            fs: fs,
            padConfig: .fixture(fs: fs),
            mediaScanner: StubScanner(paths: [playlistPath]),
            databaseStore: RetroArchDatabaseStore(executable: "/fake/RetroArch.app/Contents/MacOS/RetroArch", fs: fs, home: URL(fileURLWithPath: "/fake/home")),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )

        let games = await loadGames(from: provider)

        let game = try XCTUnwrap(games.first, "the playlist only exists in the injected filesystem")
        XCTAssertEqual(game.title, "Super Mario World")
        XCTAssertEqual(game.emulatorID, "retroarch")
        XCTAssertTrue(game.shortName.hasSuffix("/Super Mario World"))
    }
}
