import XCTest
@testable import OmniEmu

/// OmniEmu's own folders per console, and configs from before there were any.
@MainActor
final class ConsoleStorageTests: XCTestCase {
    private let storage = ConsoleStorage(root: URL(fileURLWithPath: "/store", isDirectory: true))

    // MARK: - Layout

    func testEachConsoleHasAGamesAndASupportFolder() {
        XCTAssertEqual(storage.games(of: "psx").path, "/store/PlayStation/games")
        XCTAssertEqual(storage.support(of: "psx").path, "/store/PlayStation/support")
        XCTAssertEqual(storage.games(of: "genesis").path, "/store/Sega Genesis/games")
        XCTAssertEqual(storage.games(of: "dos").path, "/store/MS-DOS/games")
        XCTAssertEqual(ConsoleStorage(paths: .fixture).root, AppPaths.fixture.supportDirectory)
    }

    /// These names are on users' disks: changing one loses their games.
    func testFolderNamesStayWhatTheyAre() {
        XCTAssertEqual(ConsoleCatalog.all.map { ConsoleStorage.folderName(of: $0.key) }, [
            "Arcade", "Atari 2600", "MS-DOS", "Atari 5200", "NES", "Sega SG-1000", "Sega Master System", "Atari 7800",
            "PC Engine", "Sega Genesis", "PC Engine CD", "Game Boy", "Atari Lynx", "Neo Geo", "Sega Game Gear",
            "Super Nintendo", "Sega CD", "Sega Saturn", "PlayStation", "Nintendo 64", "Game Boy Color", "Neo Geo Pocket",
            "Sega Dreamcast", "Neo Geo Pocket Color", "PlayStation 2", "Game Boy Advance", "GameCube", "Xbox", "Nintendo DS", "PlayStation Portable",
            "Xbox 360", "PlayStation 3", "Wii", "Wii U", "PlayStation 4",
        ])
    }

    func testFoldersOfUnknownConsolesStayApartAndInside() {
        XCTAssertEqual(ConsoleStorage.folderName(of: "coleco"), "coleco")
        XCTAssertEqual(ConsoleStorage.folderName(of: "a/../b"), "a-..-b")
        XCTAssertEqual(ConsoleStorage.folderName(of: ".."), " (console)")
        XCTAssertEqual(ConsoleStorage.folderName(of: "player"), "player (console)", "OmniEmu keeps other things there")
        XCTAssertEqual(ConsoleStorage.folderName(of: "arcade games"), "arcade games")
        XCTAssertEqual(ConsoleStorage.folderName(of: "playstation"), "playstation (console)")
        let own = ["artwork", "artwork-custom", "dos", "ini", "plugins", "player", "recovered game files", "retroarch-launch"]
        XCTAssertTrue(ConsoleCatalog.all.allSatisfy { !own.contains(ConsoleStorage.folderName(of: $0.key).lowercased()) })
    }

    // MARK: - The default folder as an entry

    private func decoded(_ platform: PlatformConfig) throws -> PlatformConfig {
        try PropertyListDecoder().decode(PlatformConfig.self, from: PropertyListEncoder().encode(platform))
    }

    func testAPlatformFromBeforeGetsTheDefaultFolderAfterItsOwn() throws {
        let old = try JSONDecoder().decode(
            PlatformConfig.self, from: Data(#"{"key":"psx","gameDirectories":["/Volumes/Games/PS1"]}"#.utf8)
        )
        XCTAssertEqual(old.gameFolders(in: storage), ["/Volumes/Games/PS1", "/store/PlayStation/games"])
    }

    func testRemovingTheDefaultFolderHolds() throws {
        var platform = PlatformConfig(key: "psx", gameDirectories: ["/mine"])
        platform.setGameFolders(["/mine"], in: storage)
        let elsewhere = ConsoleStorage(root: URL(fileURLWithPath: "/elsewhere", isDirectory: true))
        let restarted = try decoded(platform)
        XCTAssertEqual(restarted.gameFolders(in: storage), ["/mine"])
        XCTAssertEqual(restarted.gameFolders(in: elsewhere), ["/mine"], "nor does another storage folder bring it back")
        platform.setGameFolders([], in: storage)
        XCTAssertEqual(try decoded(platform).gameFolders(in: elsewhere), [])
        platform.setGameFolders(["/store/PlayStation/games"], in: storage)
        XCTAssertEqual(platform, PlatformConfig(key: "psx"), "chosen by hand it is the default again")
        XCTAssertEqual(platform.gameFolders(in: elsewhere), ["/elsewhere/PlayStation/games"])
    }

    func testRemovalSurvivesSavingAndLoadingTheConfig() throws {
        let fs = FakeFS()
        var config = AppConfig(
            emulators: [EmulatorConfig(id: BackendID.duckStation, displayName: "DuckStation", executable: "/d")],
            disabledEmulatorIDs: [], platforms: [PlatformConfig(key: "psx", usesDefaultFolder: false)], setupCompleted: true,
            cabinetScreenIndex: 0, downloadArtwork: false, thumbnailSystems: [:], recoil: nil, sindenBorder: nil,
            paths: .fixture, configDirectory: AppPaths.fixture.supportDirectory
        )
        try config.save(fs: fs)
        for _ in 0 ..< 2 {
            config = AppConfig.load(
                fs: fs, paths: .fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] }
            )
            XCTAssertEqual(config.platforms.first { $0.key == "psx" }?.gameFolders(in: config.storage), [])
            try config.save(fs: fs)
        }
    }

    func testPreferencesAndLiveSettingsNoticeTheChange() {
        let kept = PlatformConfig(key: "psx"), removed = PlatformConfig(key: "psx", usesDefaultFolder: false)
        XCTAssertFalse(PreferencesModel.normalizedPlatform(removed).usesDefaultFolder)
        func selection(_ platform: PlatformConfig) -> ConsoleEmulatorSelection {
            ConsoleEmulatorSelection(
                picks: [:], emulators: [EmulatorConfig(id: BackendID.duckStation, displayName: "D", executable: "/d")],
                platforms: [platform], storage: storage
            )
        }
        XCTAssertEqual(selection(kept).fingerprint, 0, "an update does not make the library scan again")
        XCTAssertNotEqual(selection(removed).fingerprint, 0)
        let duckStation = EmulatorConfig(id: BackendID.duckStation, displayName: "D", executable: "/d")
        XCTAssertEqual(selection(kept).addingPlatformFolders(to: duckStation).mediaDirectories.map(\.path), ["/store/PlayStation/games"])
        XCTAssertEqual(selection(removed).addingPlatformFolders(to: duckStation).mediaDirectories, [])
    }

    // MARK: - Existing setups

    private func games(of emulatorID: String, config: AppConfig, fs: FakeFS) async throws -> [GameDefinition] {
        let selection = ConsoleEmulatorSelection(
            picks: config.consoleEmulators, emulators: config.emulators, platforms: config.platforms, storage: config.storage
        )
        let emulator = try XCTUnwrap(config.emulators.first { $0.id == emulatorID })
        let provider = try XCTUnwrap(EmulatorProviderFactory.make(
            config: selection.addingPlatformFolders(to: emulator),
            dependencies: EmulatorProviderFactory.Dependencies(
                host: .fake(files: fs), paths: config.paths, allowCategoryDownload: false,
                gameMappings: MAMEGameMappingStore(paths: config.paths, fs: fs),
                pickedConsoles: selection.pickedConsoles(for: emulatorID),
                consoleKeys: selection.consoleKeys(runBy: emulatorID)
            )
        ))
        return await withCheckedContinuation { continuation in provider.loadGames { continuation.resume(returning: $0) } }
    }

    /// A share with several platforms in the user's own layout, configured
    /// the way earlier versions stored it.
    func testASharesOwnLayoutIsScannedAsBeforeAndLeftAlone() async throws {
        let fs = FakeFS(strict: true)
        let share = URL(fileURLWithPath: "/Volumes/Games", isDirectory: true)
        let bios = Data("PS1 BIOS".utf8) + Data(count: 512 * 1024 - 8)
        for (path, contents) in [
            ("PS1/Tekken 3 (USA)/Tekken 3 (USA).chd", Data("t".utf8)), ("PS1/bios/scph.rom", bios),
            ("ps2/Ico (Europe).iso", Data("i".utf8)), ("Nintendo/n64/Zelda.z64", Data("z".utf8)),
            ("Nintendo/NES/Contra.nes", Data("c".utf8)), ("saturn/Nights.chd", Data("n".utf8)),
            ("saturn/Nights.srm", Data("save".utf8)),
        ] {
            let file = share.appendingPathComponent(path, isDirectory: false)
            try fs.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fs.writeData(contents, to: file, options: [])
        }
        try fs.createDirectory(at: AppPaths.fixture.supportDirectory, withIntermediateDirectories: true)
        func emulator(_ id: String, _ directories: [[String: String]] = [], artwork: [String] = []) -> [String: Any] {
            ["id": id, "displayName": id, "executable": "/apps/\(id)", "mediaDirectories": directories,
             "artworkDirectories": artwork, "ownMediaDirectories": directories, "ownArtworkDirectories": artwork,
             "extraArgs": [String](), "lightgunExtraArgs": [String]()]
        }
        let stored: [String: Any] = [
            "emulators": [
                emulator(BackendID.duckStation), emulator(BackendID.pcsx2),
                emulator(BackendID.libretro, [["path": "/Volumes/Games/Nintendo"], ["path": "/Volumes/Games"]], artwork: ["/Volumes/Games/art"]),
            ],
            "disabledEmulatorIDs": [String](), "setupCompleted": true,
            "platforms": [
                ["key": "psx", "gameDirectories": ["/Volumes/Games/PS1"], "artworkDirectories": ["/Volumes/Games/covers"]],
                ["key": "ps2", "gameDirectories": ["/Volumes/Games/ps2"]], ["key": "n64"], ["key": "nes"], ["key": "saturn"],
            ],
            "consoleEmulators": ["n64": BackendID.libretro, "saturn": BackendID.libretro],
            "cabinetScreenIndex": 0, "downloadArtwork": false, "thumbnailSystems": [String: String](),
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: stored, format: .xml, options: 0)
        let config = try PropertyListDecoder.forConfig().decode(AppConfig.self, from: data)
        let before = fs.paths(below: share)

        for installed in [BackendID.duckStation, BackendID.pcsx2] {
            let games = try await games(of: installed, config: config, fs: fs)
            XCTAssertEqual(games, [], "the built-in player runs these by default")
        }
        let builtIn = try await games(of: BackendID.libretro, config: config, fs: fs)
        XCTAssertEqual(builtIn.map(\.consoleKey).sorted(), ["n64", "nes", "ps2", "psx", "saturn"], "each once, by type and folder name")
        XCTAssertEqual(
            Set(builtIn.filter { ["psx", "ps2"].contains($0.consoleKey) }.map(\.mediaURL.path)),
            ["/Volumes/Games/PS1/Tekken 3 (USA)/Tekken 3 (USA).chd", "/Volumes/Games/ps2/Ico (Europe).iso"]
        )

        // Picked, the installed emulators go on listing them as before.
        var picked = config
        picked.consoleEmulators.merge(["psx": BackendID.duckStation, "ps2": BackendID.pcsx2]) { $1 }
        let psx = try await games(of: BackendID.duckStation, config: picked, fs: fs)
        XCTAssertEqual(psx.map(\.mediaURL.path), ["/Volumes/Games/PS1/Tekken 3 (USA)/Tekken 3 (USA).chd"])
        let ps2 = try await games(of: BackendID.pcsx2, config: picked, fs: fs)
        XCTAssertEqual(ps2.map(\.mediaURL.path), ["/Volumes/Games/ps2/Ico (Europe).iso"])
        let rest = try await games(of: BackendID.libretro, config: picked, fs: fs)
        XCTAssertEqual(rest.map(\.consoleKey).sorted(), ["n64", "nes", "saturn"])
        XCTAssertEqual(config.emulators.first { $0.id == BackendID.libretro }?.artworkDirectories, ["/Volumes/Games/art"])
        XCTAssertEqual(
            config.emulatorsWithPlatformFolders.first { $0.id == BackendID.libretro }?.artworkDirectories, ["/Volumes/Games/art", "/Volumes/Games/covers"]
        )
        XCTAssertEqual(fs.paths(below: share), before, "nothing made, moved or deleted on the share")

        // Saved again, everything the settings no longer show is kept.
        let again = try PropertyListDecoder.forConfig().decode(AppConfig.self, from: PropertyListEncoder().encode(config))
        XCTAssertEqual(again.platforms, config.platforms)
        XCTAssertEqual(again.emulators.map(\.mediaDirectories), config.emulators.map(\.mediaDirectories))
        XCTAssertEqual(again.emulators.map(\.artworkDirectories), config.emulators.map(\.artworkDirectories))
    }

    func testABIOSBesideTheGamesOnAShareIsStillFound() throws {
        let fs = FakeFS(strict: true)
        let share = URL(fileURLWithPath: "/Volumes/Games/ps2", isDirectory: true)
        try fs.createDirectory(at: share.appendingPathComponent("bios", isDirectory: true), withIntermediateDirectories: true)
        let bios = Data("ROMVER".utf8) + Data(count: (4 << 20) - 6)
        try fs.writeData(bios, to: share.appendingPathComponent("bios/any.bin", isDirectory: false), options: [])
        let before = fs.paths(below: share)
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "ps2"))
        system.firmwareFolders = []
        let store = ConsoleFirmwareStoreImpl(
            player: LibretroFirmwareStoreImpl(directory: URL(fileURLWithPath: "/store/Player/System", isDirectory: true), files: fs),
            support: ConsoleSupportStoreImpl(storage: storage, files: fs)
        )
        store.collect(for: system, near: [share])
        XCTAssertTrue(store.isReady(system))
        XCTAssertEqual(fs.paths(below: share), before)
        XCTAssertFalse(fs.fileExists(atPath: "/store/PlayStation 2"), "scans make no folders")
    }

    // MARK: - MAME

    func testMAMEIsGivenItsDefaultFoldersWithoutHidingItsOwn() {
        func searched(_ configured: [String], _ game: String) -> [String] {
            MAMEROMFolders(configured: configured, storage: storage).searched(for: .fixture(shortName: "g", mediaPath: game))
        }
        let own = ["/store/Arcade/games", "/store/Arcade/support", "/store/Neo Geo/support"]
        XCTAssertEqual(searched(["/roms"], "/roms/g.zip"), ["/roms"] + own)
        XCTAssertEqual(searched([], "/store/Arcade/games/g.zip"), own)
        XCTAssertEqual(searched([], "/elsewhere/g.zip"), [], "mame.ini goes on deciding")
    }

    // MARK: - Notice

    private final class Memory: NoGameFoldersMemory { var wasTold = false }
    @MainActor private final class Prompt: NoGameFoldersPrompting {
        var locations: [String] = []
        func offerFolders(defaultLocation: String) -> Bool {
            locations.append(defaultLocation)
            return true
        }
    }

    private func config(_ platforms: [PlatformConfig], emulators: [EmulatorConfig] = [], setUp: Bool = true) -> AppConfig {
        AppConfig(
            emulators: emulators, disabledEmulatorIDs: [], platforms: platforms, setupCompleted: setUp, cabinetScreenIndex: 0,
            downloadArtwork: false, thumbnailSystems: [:], recoil: nil, sindenBorder: nil,
            paths: .fixture, configDirectory: AppPaths.fixture.supportDirectory
        )
    }

    func testTheNoticeAboutNoFoldersShowsOnce() {
        let prompt = Prompt()
        let notice = NoGameFoldersNotice(memory: Memory(), prompt: prompt)
        var opened = 0
        let empty = PlatformConfig(key: "psx", usesDefaultFolder: false)
        notice.show(for: config([PlatformConfig(key: "psx")])) { opened += 1 }
        // Offline or not, a share is a folder.
        notice.show(for: config([PlatformConfig(key: "psx", gameDirectories: ["/Volumes/Gone"], usesDefaultFolder: false)])) { opened += 1 }
        let playlists = EmulatorConfig(id: BackendID.retroArch, displayName: "R", executable: "/r", mediaDirectories: [MediaDirectoryConfig(path: "/p")])
        notice.show(for: config([empty], emulators: [playlists])) { opened += 1 }
        notice.show(for: config([empty], setUp: false)) { opened += 1 }
        XCTAssertEqual(prompt.locations, [])
        notice.show(for: config([empty])) { opened += 1 }
        notice.show(for: config([empty])) { opened += 1 }
        XCTAssertEqual(prompt.locations, ["/fake/support"])
        XCTAssertEqual(opened, 1)
    }
}
