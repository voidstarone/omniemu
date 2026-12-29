import PlayerControl
import XCTest
@testable import OmniEmu

@MainActor
private final class FakeCores: LibretroCoreStore {
    var installed: Set<String> = []
    var failures: [String: String] = [:]
    private(set) var requested: [String] = []

    func installedCore(_ core: LibretroCoreID) -> URL? {
        installed.contains(core.name) ? URL(fileURLWithPath: "/cores/\(core.fileName)") : nil
    }
    func install(_ core: LibretroCoreID) { requested.append(core.name) }
    func failure(of core: LibretroCoreID) -> String? { failures[core.name] }
    func isInstalling(_ core: LibretroCoreID) -> Bool { false }
    func addObserver(_ handler: @escaping @MainActor () -> Void) {}
}

private final class RecordingProcess: ProcessLaunching {
    let isRunning = false
    let launchedPID: Int32? = nil
    private(set) var arguments: [String]?

    func launch(
        executable: URL,
        arguments: [String],
        workingDirectory: URL?,
        environment: [String: String]?,
        label: String,
        onTermination: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool {
        self.arguments = arguments
        return true
    }

    func terminate() {}
}

private struct FakeFirmware: LibretroFirmwareStore {
    var ready = true
    func isReady(_ system: LibretroSystem) -> Bool { ready }
    func isReady(_ system: LibretroSystem, for region: GameRegion?) -> Bool { ready }
    func recognized(in picked: [URL], for system: LibretroSystem) -> [RecognizedFirmware] { [] }
    func collect(for system: LibretroSystem, near directories: [URL]) {}
    func installed(for system: LibretroSystem) -> [LibretroFirmware] { ready ? system.firmware : [] }
    func add(_ picked: [URL], for system: LibretroSystem) -> Bool { ready }
}

private struct StubZips: ZipDirectoryReading {
    var members: [String: [ZipMember]] = [:]
    func members(ofArchive url: URL) -> [ZipMember]? { members[url.lastPathComponent] }
}

/// Every file has the one size, or none is there.
private struct SizedFiles: FileDescribing {
    let size: UInt64?
    func describe(_ file: URL) throws -> FileDescription {
        guard let size else { throw CocoaError(.fileReadNoSuchFile) }
        return FileDescription(
            url: file, isDirectory: false, isRegularFile: true, size: Int64(size), modified: .distantPast
        )
    }

    func describeContents(of directory: URL) throws -> [FileDescription] { [] }
}

private func member(_ path: String..., size: UInt64) -> ZipMember {
    ZipMember(path: path, size: size, crc32: 0)
}

final class LibretroGameIdentifierTests: XCTestCase {
    private func console(_ name: String, size: UInt64? = nil, zip: [ZipMember]? = nil, group: String? = nil, optional: [String] = []) -> String? {
        let identifier = LibretroGameIdentifierImpl(
            zipReader: StubZips(members: zip.map { [name: $0] } ?? [:]),
            discReader: UnreadableGameFiles(), files: SizedFiles(size: size)
        )
        return identifier.system(
            of: URL(fileURLWithPath: "/g/\(name)"),
            group: group,
            among: LibretroSystem.standard + LibretroSystem.onDemand.filter { optional.contains($0.console.key) }
        )?.console.key
    }

    func testFileTypes() {
        XCTAssertEqual(console("a.nes"), "nes")
        XCTAssertEqual(console("a.SFC"), "snes")
        XCTAssertEqual(console("a.gen"), "genesis")
        XCTAssertEqual(console("a.gb"), "gb")
        XCTAssertEqual(console("a.gbc"), "gbc")
        XCTAssertNil(console("a.iso"))
    }

    func testDiscsGoByTheirFolder() {
        let all = LibretroSystem.onDemand.map(\.console.key)
        XCTAssertNil(console("psp/a.iso"))
        XCTAssertEqual(console("psp/A/a.iso", optional: all), "psp")
        XCTAssertEqual(console("Sega Saturn/a.chd", optional: all), "saturn")
        XCTAssertEqual(console("x/a.chd", group: "psx", optional: all), "psx")
        XCTAssertNil(console("saturn/a.chd", optional: ["psx"]), "a console the player was not picked for")
        XCTAssertEqual(console("ps2/games/a.iso", optional: all), "ps2")
        XCTAssertEqual(console("ps2/a.cso", optional: all), "ps2")
        XCTAssertEqual(console("psp/a.cso", optional: all), "psp")
        XCTAssertNil(console("ps2/a.iso", optional: ["psp"]))
        XCTAssertEqual(console("gamecube/a.rvz", optional: all), "gamecube")
        XCTAssertEqual(console("wii/a.rvz", optional: all), "wii")
        XCTAssertEqual(console("x/a.wbfs", optional: all), "wii")
        XCTAssertNil(console("wii/a.rvz", optional: ["gamecube"]), "a console the player was not picked for")
        XCTAssertEqual(console("PlayStation 3/a.iso", optional: all), "ps3")
        XCTAssertNil(console("x/a.chd", optional: all), "could be any of them")
        XCTAssertEqual(console("x/a.chd", optional: ["dreamcast"]), "dreamcast")
        XCTAssertEqual(console("x/a.gdi", optional: all), "dreamcast")
        XCTAssertEqual(console("Mega-CD/a.iso", optional: all), "segacd")
        XCTAssertEqual(console("mastersystem/a.sg", optional: all), "sg1000")
        XCTAssertEqual(console("a.gg", optional: all), "gamegear")
        XCTAssertEqual(console("a.gba", optional: all), "gba")
        XCTAssertNil(console("a.sms"))
        XCTAssertEqual(console("a.zip", zip: [member("Game.z64", size: 8_388_608)], optional: all), "n64")
    }

    func testNintendoDiscsKeptTogetherGoByTheDisc() {
        struct Discs: NintendoDiscReading {
            func disc(at url: URL) -> NintendoDisc? {
                NintendoDisc(
                    platform: url.lastPathComponent.hasPrefix("wii") ? .wii : .gameCube, gameID: nil, title: nil
                )
            }
        }
        let identifier = LibretroGameIdentifierImpl(zipReader: StubZips(), discReader: Discs(), files: SizedFiles(size: nil))
        for group in ["gamecube", "wii"] {
            let found = ["wii sports.iso", "melee.iso"].map {
                identifier.system(of: URL(fileURLWithPath: "/discs/\($0)"), group: group, among: LibretroSystem.all)?.console.key
            }
            XCTAssertEqual(found, ["wii", "gamecube"], group)
        }
        XCTAssertNil(identifier.system(
            of: URL(fileURLWithPath: "/discs/wii sports.iso"), group: "gamecube",
            among: LibretroSystem.systems(forConsoleKeys: ["gamecube"])
        ), "another emulator's game")
    }

    func testROMSetsGoByTheirFolder() {
        let chips = [member("201-p1.bin", size: 2_097_152)]
        XCTAssertEqual(console("neogeo/games/mslug.zip", zip: chips, optional: ["neogeo"]), "neogeo")
        XCTAssertEqual(console("x/mslug.zip", zip: chips, group: "neogeo", optional: ["neogeo"]), "neogeo")
        XCTAssertNil(console("neogeo/neogeo.zip", zip: chips, optional: ["neogeo"]), "the BIOS is no game")
        XCTAssertNil(console("neogeo/mslug.zip", zip: chips), "not picked for the console")
        XCTAssertNil(console("x/mslug.zip", zip: chips, optional: ["neogeo"]))
        XCTAssertEqual(
            console("a.zip", zip: [member("a.sfc", size: 524_288)], group: "snes", optional: ["neogeo"]), "snes",
            "other consoles' zips still go by their contents"
        )
    }

    func testMarkdownIsNotAMegaDriveGame() {
        XCTAssertEqual(console("Sonic.md", size: 524_288), "genesis")
        XCTAssertNil(console("README.md", size: 4096))
        XCTAssertNil(console("CHANGELOG.md", size: 70_001))
        XCTAssertNil(console("gone.md"))
    }

    func testZipsGoByTheirLargestGame() {
        XCTAssertEqual(
            console("a.zip", zip: [member("README.md", size: 900), member("sub", "Game (U).smc", size: 524_288)]),
            "snes"
        )
        XCTAssertNil(console("mame.zip", zip: [member("rom.u1", size: 65_536)]))
        XCTAssertNil(console("broken.zip"))
    }
}

@MainActor
final class LibretroProviderTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private let cores = FakeCores()
    private let process = RecordingProcess()
    private let paths = AppPaths(
        supportDirectory: URL(fileURLWithPath: "/support", isDirectory: true),
        cacheDirectory: URL(fileURLWithPath: "/cache", isDirectory: true)
    )

    private func provider(
        files: [String] = [],
        folders: [MediaDirectoryConfig] = [],
        zips: StubZips = StubZips(),
        firmware: FakeFirmware = FakeFirmware(),
        picked: [PickedConsole] = [],
        scanners: [String: ConsoleGameScanning] = [:],
        controllers: ControllerChoosing? = nil,
        gameFacts: [String: GameFactsSource] = [:],
        fs realFiles: FileSystem? = nil,
        extraArgs: [String] = [],
        systems: [LibretroSystem] = LibretroSystem.all
    ) -> LibretroProvider {
        let fs = FakeFS()
        for file in files.map({ $0.hasPrefix("/") ? $0 : "/games/\($0)" }) {
            fs.addFile(file)
            fs.addDir((file as NSString).deletingLastPathComponent)
        }
        return LibretroProvider(
            config: EmulatorConfig(
                id: BackendID.libretro,
                displayName: "Built-in Player",
                executable: "/fake/OmniEmuPlayer",
                mediaDirectories: folders + [MediaDirectoryConfig(path: "/games")],
                extraArgs: extraArgs,
                lightgunExtraArgs: extraArgs
            ),
            folders: LibretroPlayerFolders(paths: paths),
            cores: cores,
            firmware: firmware,
            fs: realFiles ?? fs,
            mediaScanner: MediaScannerImpl(fs: realFiles ?? fs),
            systems: systems,
            pickedConsoles: picked,
            storage: ConsoleStorage(paths: paths),
            identifier: LibretroGameIdentifierImpl(zipReader: zips, discReader: UnreadableGameFiles(), files: SizedFiles(size: nil)),
            scanners: scanners,
            controllers: controllers,
            gameFacts: gameFacts,
            processLauncher: process,
            inheritedEnvironment: [:]
        )
    }

    private var nesGame: GameDefinition {
        .fixture(emulatorID: BackendID.libretro, mediaPath: "/games/Tetris.zip", consoleKey: "nes").named(by: .standard)
    }

    func testListsGamesPerConsoleAndFetchesOnlyTheirCores() async {
        let provider = provider(
            files: ["Tetris (USA).nes", "Tetris (USA).zip", "Tetris (USA).gb", "Zelda DX (U) [C][!].gbc", "pacman.zip"],
            zips: StubZips(members: [
                "Tetris (USA).zip": [member("Tetris (USA).nes", size: 49_168)],
                "pacman.zip": [member("pacman.6e", size: 4096)],
            ])
        )
        let games = await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }

        XCTAssertEqual(games.map(\.shortName), ["gb/Tetris (USA)", "nes/Tetris (USA)", "gbc/Zelda DX (U) [C][!]"])
        XCTAssertEqual(games.map(\.title), ["Tetris", "Tetris", "Zelda DX"])
        XCTAssertEqual(games.map(\.systemKey), ["libretro:gb", "libretro:nes", "libretro:gbc"])
        XCTAssertEqual(cores.requested.sorted(), ["gambatte", "nestopia"])
    }

    private func games(of provider: LibretroProvider) async -> [String] {
        await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0.map(\.shortName)) }
        }
    }

    func testListsAPickedConsoleFromItsPlatformFolder() async {
        let files = ["/discs/Tekken 3.chd", "/games/Contra.nes"]
        let unpicked = await games(of: provider(files: files))
        XCTAssertEqual(unpicked, ["nes/Contra"])
        let picked = PickedConsole(
            key: "psx",
            sourceEmulatorIDs: [BackendID.duckStation]
        )
        let listed = await games(of: provider(files: files, folders: [MediaDirectoryConfig(path: "/discs", group: "psx")], picked: [picked]))
        XCTAssertEqual(listed, ["psx/Tekken 3", "nes/Contra"])
    }

    func testPlayStationGamesTakeTheirFactsFromDuckStation() async throws {
        let file = fs.temporaryDirectory.appendingPathComponent("gamedb-\(UUID().uuidString).yaml")
        defer { try? fs.removeItem(at: file) }
        try fs.put("""
        SLUS-00481:
          name: "Point Blank"
          saveName: "Point Blank (USA)"
          multitap: false
          metadata:
            maxPlayers: 8
            genre: "Shooter"
        """, at: file)
        let provider = provider(
            files: ["/discs/Point Blank (USA).cue"],
            folders: [MediaDirectoryConfig(path: "/discs", group: "psx")],
            picked: [PickedConsole(key: "psx", sourceEmulatorIDs: [])],
            gameFacts: ["psx": DuckStationGameFactsImpl(gameDB: DuckStationGameDB(candidates: [file], files: fs))]
        )
        let games = await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }
        XCTAssertEqual(games.map(\.players), [2])
        XCTAssertEqual(games.map(\.serial), ["SLUS-00481"])
        XCTAssertEqual(games.map(\.genre), ["Shooter"])
        XCTAssertEqual(games.map(\.isLightGun), [true])
    }

    func testNeoGeoSetsGetTheirRealTitles() async {
        let provider = provider(
            files: ["/neogeo/mslug.zip", "/neogeo/unknown.zip"],
            folders: [MediaDirectoryConfig(path: "/neogeo", group: "neogeo")],
            picked: [PickedConsole(key: "neogeo", sourceEmulatorIDs: [])],
            gameFacts: EmulatorBackend.libretro.gameFacts(EmulatorConfig(id: BackendID.libretro, displayName: "", executable: ""), .fake(files: RealDisk.files, bundle: .main))
        )
        let games = await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }
        XCTAssertEqual(Set(games.map(\.title)), ["Metal Slug - Super Vehicle-001", "unknown"])
        let slug = games.first { $0.shortName == "neogeo/mslug" }
        XCTAssertEqual(slug?.year, "1996")
        XCTAssertEqual(slug?.publisher, "Nazca")
    }

    func testMissingBIOSBlocksTheLaunch() throws {
        cores.installed = ["mednafen_psx_hw"]
        let game = GameDefinition.fixture(emulatorID: BackendID.libretro, consoleKey: "psx")
        let blocked = try XCTUnwrap(provider(firmware: FakeFirmware(ready: false)).launcher as? LaunchReadinessChecking)
        XCTAssertTrue(blocked.launchProblem(for: game)?.contains("BIOS") ?? false)
        let ready = try XCTUnwrap(provider().launcher as? LaunchReadinessChecking)
        XCTAssertNil(ready.launchProblem(for: game))
    }

    func testDiscConsolesTakeGunsInTheFirstPorts() {
        let options = [
            "--option", "beetle_psx_hw_analog_toggle=enabled",
            "--option", "beetle_psx_hw_gun_cursor=off",
            "--option", "beetle_psx_hw_renderer=software",
        ]
        let gunCon = ["--guns", "--device", "0=260", "--device", "1=260"] + options
        let justifier = ["--guns", "--device", "0=516", "--device", "1=516"] + options
        XCTAssertEqual(gunArguments(console: "psx", title: "Time Crisis"), gunCon)
        XCTAssertEqual(gunArguments(console: "psx", title: "Die Hard Trilogy 2 - Viva Las Vegas"), gunCon)
        XCTAssertEqual(gunArguments(console: "psx", title: "Die Hard Trilogy"), justifier)
        XCTAssertEqual(gunArguments(console: "psx", title: "Lethal Enforcers I & II"), justifier)
        XCTAssertEqual(gunArguments(console: "dreamcast", title: "Virtua Cop 2"), [
            "--guns", "--device", "0=4", "--device", "1=4", "--device", "2=1", "--device", "3=1",
            "--option", "reicast_per_content_vmus=All VMUs",
        ])
        XCTAssertEqual(gunArguments(console: "saturn", title: "Virtua Cop").prefix(5), [
            "--guns", "--device", "0=516", "--device", "1=516",
        ])
        XCTAssertEqual(gunArguments(console: "ps2", title: "Time Crisis 2"), [
            "--guns", "--guncon2",
            "--option", "pcsx2_lightgun=both",
            "--option", "pcsx2_lightgun_crosshair=disabled",
            "--option", "pcsx2_osd_messages=disabled",
            "--option", "pcsx2_renderer=metal",
            "--option", "pcsx2_upscale_multiplier=3",
        ])
        XCTAssertEqual(gunArguments(console: "psx", title: "Tekken 3", isLightGun: false).suffix(6), [
            "--device", "0=517", "--device", "1=517", "--option", "beetle_psx_hw_analog_toggle=enabled",
        ])
    }

    func testGunButtonsFollowTheLayoutUnderTheirPlayerNames() throws {
        func buttons(_ console: String, _ title: String, _ layout: GunLayout? = nil) throws -> [String] {
            let gun = try XCTUnwrap(LibretroLightGun.gun(consoleKey: console, title: title))
            return gun.buttonArguments([1: layout ?? .standard(gun.key)]).filter { $0 != "--gun-button" }
        }
        XCTAssertEqual(try buttons("psx", "Time Crisis"), ["1:a=1", "1:b=3", "1:offscreen=2", "1:trigger=0"])
        XCTAssertEqual(try buttons("snes", "Battle Clash"), [
            "1:a=1", "1:trigger=0", "1:start=3", "1:offscreen=2", "1:b=4",
        ])
        let swapped = GunLayout(bindings: ["trigger": [.control(.east), .control(.dpadLeft)], "offscreen": []])
        XCTAssertEqual(
            try buttons("arcade", "The House of the Dead"),
            ["1:a=1", "1:b=2", "1:select=4", "1:start=3", "1:trigger=0", "1:offscreen=2"],
            "the magazine button both is the third button and reloads"
        )
        XCTAssertEqual(try buttons("sms", "Rescue Mission", swapped), ["1:offscreen=", "1:trigger=1,11"])
        // A gun input without a name would do nothing when rebound.
        for gun in ConsoleGunCatalog.guns {
            let own = try XCTUnwrap(LibretroLightGun.all.first { $0.key == gun.key }, gun.key)
            XCTAssertEqual(own.buttonArguments([1: .standard(gun.key)]).count, (gun.defaults.count + own.constantActions.count) * 2, gun.key)
        }
    }

    func testWiiGunsAreRemotesThatPoint() {
        XCTAssertEqual(gunArguments(console: "wii", title: "Ghost Squad"), [
            "--guns", "--wii-remotes",
            "--device", "0=1", "--device", "1=1", "--device", "2=769", "--device", "3=769",
            "--option", "dolphin_efb_scale=3",
            "--option", "dolphin_hotkey_sideways_toggle=Disabled",
            "--option", "dolphin_ir_mode=2",
            "--option", "dolphin_ir_offset=15",
            "--option", "dolphin_ir_pitch=100",
            "--option", "dolphin_ir_yaw=100",
            "--option", "dolphin_osd_enabled=disabled",
            "--option", "dolphin_swing_modifier=L3",
        ])
    }

    func testWiiPlayersHoldWhatTheyChose() {
        final class Choices: ControllerChoosing {
            func controllerKey(of player: Int, in game: GameDefinition) -> String {
                [1: ConsoleControllerCatalog.sidewaysWiiRemoteKey, 2: ConsoleControllerCatalog.gameCubeOnWiiKey][player] ?? game.consoleKey
            }
        }
        cores.installed = ["dolphin"]
        let choices = Choices()
        let provider = provider(controllers: choices)
        _ = provider.launcher.launch(.fixture(emulatorID: BackendID.libretro, consoleKey: "wii"), lightGuns: true)
        let arguments = process.arguments ?? []
        XCTAssertEqual(zip(arguments, arguments.dropFirst()).filter { $0.0 == "--device" }.map(\.1), ["0=513", "1=1537", "2=769", "3=769"])
        XCTAssertFalse(arguments.contains("--guns"))
    }

    /// Every controller the Controls pane offers must reach the core.
    func testWiiCoreKnowsEveryController() throws {
        let wii = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "wii"))
        XCTAssertEqual(Set(wii.controllers.keys), Set(ConsoleControllerCatalog.controllerKeys(forConsoleKey: "wii")))
    }

    func testPlayStation3FoldersOpenByTheirDiscFile() throws {
        let folder = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fs.removeItem(at: folder) }
        try fs.createDirectory(at: folder.appendingPathComponent("PS3_GAME"), withIntermediateDirectories: true)
        try fs.writeData(Data(), to: folder.appendingPathComponent("PS3_GAME/PARAM.SFO"), options: [])
        cores.installed = ["rpcs3"]
        let provider = provider(fs: fs)
        let game = GameDefinition.fixture(emulatorID: BackendID.libretro, mediaPath: folder.path, consoleKey: "ps3")
        _ = provider.launcher.launch(game, lightGuns: false)
        let arguments = process.arguments ?? []
        XCTAssertTrue(arguments.contains(folder.appendingPathComponent("PS3_GAME/PARAM.SFO").path), "\(arguments)")
        XCTAssertTrue(zip(arguments, arguments.dropFirst()).contains { $0 == ("--title", game.title) })
    }

    func testPlayStation3GunsAreMoves() {
        XCTAssertEqual(gunArguments(console: "ps3", title: "The Shoot").prefix(2), ["--guns", "--moves"])
    }

    func testMoveIsOnForGunGamesOnly() throws {
        let fs = FakeFS()
        let settings = PS3MoveSettingsImpl(directory: URL(fileURLWithPath: "/rpcs3"), fileSystem: fs)
        // Before the core has ever run there is no file.
        try settings.prepare(gun: LibretroLightGun.gun(consoleKey: "ps3", title: "The Shoot"))
        XCTAssertEqual(
            fs.string(atPath: "/rpcs3/config.yml"),
            "Input/Output:\n  Camera: Fake\n  Camera type: PS Eye\n  Move: Fake\n"
        )
        fs.write("/rpcs3/config.yml", "Core:\n  A: 1\nInput/Output:\n  Mouse: Raw\n  Move: Fake\nVideo:\n  B: 2\n")
        try settings.prepare(gun: nil)
        XCTAssertEqual(
            fs.string(atPath: "/rpcs3/config.yml"),
            "Core:\n  A: 1\nInput/Output:\n  Mouse: Raw\n  Camera: \"Null\"\n  Camera type: Unknown\n  Move: \"Null\"\nVideo:\n  B: 2\n"
        )
    }

    func testPlayStation3GamesComeFromTheirOwnScan() async {
        struct Scan: ConsoleGameScanning {
            func games(in directories: [MediaDirectoryConfig], isWanted: @escaping @Sendable (ScannedMedia) -> Bool) async -> [ConsoleGame] {
                ["/games/ps3/a.iso", "/games/ps2/b.iso"]
                    .map { ScannedMedia(directory: MediaDirectoryConfig(path: "/games"), url: URL(fileURLWithPath: $0)) }
                    .filter(isWanted)
                    .map { ConsoleGame(media: $0, title: "Wet", serial: "BLES-00680") }
            }
        }
        let provider = provider(
            files: ["/games/ps3/a.iso"],
            picked: [PickedConsole(key: "ps3", sourceEmulatorIDs: [])],
            scanners: ["ps3": Scan()]
        )
        let games = await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }
        XCTAssertEqual(games.map(\.shortName), ["ps3/a"])
        XCTAssertEqual(games.map(\.title), ["Wet"])
        XCTAssertEqual(games.map(\.serial), ["BLES-00680"])
    }

    func testDOSGamesAreZipsAndFoldersInADOSFolder() async {
        let fs = FakeFS()
        for file in ["/dos/doom19s.zip", "/dos/Keen/KEEN.EXE", "/games/tools.zip"] {
            fs.addFile(file)
            fs.addDir((file as NSString).deletingLastPathComponent)
        }
        let scanner = DOSGameScannerImpl(
            label: "test", mediaScanner: MediaScannerImpl(fs: fs), fs: fs, catalogs: FakeDOSGameCatalogs(),
            identifier: DOSGameScannerImpl.Identifier(
                reader: StubDOSEvidenceReader([:]), attributes: StubDOSAttributes(), cache: FakeDOSIdentificationCache()
            )
        )
        let listed = await games(of: provider(
            folders: [MediaDirectoryConfig(path: "/dos", group: "dos")],
            zips: StubZips(members: ["tools.zip": [member("TOOL.EXE", size: 1)]]),
            scanners: ["dos": scanner], fs: fs
        ))
        XCTAssertEqual(Set(listed), ["dos/doom19s", "dos/Keen"])
    }

    func testADOSGameStartsAsAComputersDisk() {
        cores.installed = ["dosbox_pure"]
        let game = GameDefinition.fixture(
            title: "Doom", emulatorID: BackendID.libretro, mediaPath: "/dos/doom19s.zip", consoleKey: "dos"
        )
        XCTAssertTrue(provider().launcher.launch(game, lightGuns: false))
        let arguments = process.arguments ?? []
        func value(_ option: String) -> String? { arguments.firstIndex(of: option).map { arguments[$0 + 1] } }
        XCTAssertEqual(value("--game"), "/dos/doom19s.zip")
        XCTAssertEqual(value("--launch-files"), "dos-drive")
        XCTAssertEqual(value("--keyboard"), "computer")
        XCTAssertEqual(value("--state-support"), "while-playing")
        XCTAssertEqual(value("--speed-control"), "dosbox-pure")
        XCTAssertEqual(value("--title"), game.title)
        XCTAssertEqual(value("--players"), "2")
        XCTAssertTrue(LibretroProvider.imports(for: LibretroSystem.system(forConsoleKey: "dos")!).folders)
    }

    func testOnlyCoresWithStatesSuspend() {
        let backend = LibretroSuspendBackendImpl(folders: LibretroPlayerFolders(paths: paths), sender: Sender(), finder: SavedStateFinderImpl(files: FakeFS()))
        XCTAssertFalse(backend.canSuspend(.fixture(emulatorID: BackendID.libretro, consoleKey: "ps3")))
        XCTAssertTrue(backend.canSuspend(.fixture(emulatorID: BackendID.libretro, consoleKey: "wii")))
    }

    func testOnlyGameBoyAdvanceMayHaveShortSaves() {
        XCTAssertEqual(gunArguments(console: "gba", title: "Metroid", isLightGun: false), ["--short-saves"])
        XCTAssertEqual(gunArguments(console: "gb", title: "Tetris", isLightGun: false), [])
    }

    func testSegasOtherConsolesTakeTheirOwnGuns() {
        XCTAssertEqual(gunArguments(console: "sms", title: "Rescue Mission"), ["--guns", "--device", "0=260"])
        XCTAssertFalse(LightGunCatalog.isLightGun(consoleKey: "sg1000", title: "Safari Hunt"), "played with the joystick")
        XCTAssertEqual(gunArguments(console: "segacd", title: "Snatcher").prefix(3), ["--guns", "--device", "1=772"])
        XCTAssertEqual(gunArguments(console: "segacd", title: "Corpse Killer").prefix(3), ["--guns", "--device", "1=516"])
    }

    func testBIOSFoldersHoldNoGames() async {
        let picked = PickedConsole(key: "sms", sourceEmulatorIDs: [])
        let listed = await games(of: provider(files: ["/games/games/Alex Kidd.sms", "/games/bios/boot.sms"], picked: [picked]))
        XCTAssertEqual(listed, ["sms/Alex Kidd"])
    }

    /// Archives often unpack to a folder inside a folder, one per disc.
    func testListsGamesInFoldersInsideFolders() async {
        let nested = [
            "/discs/Final Fantasy IX/Final Fantasy IX (Disc 1)/Final Fantasy IX (Disc 1).cue",
            "/discs/Archive/Harry Potter/Disc/Harry Potter.cue",
        ]
        let fs = FakeFS()
        for file in nested {
            fs.addFile(file)
            var folder = (file as NSString).deletingLastPathComponent
            while folder != "/" {
                fs.addDir(folder)
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        let listed = await games(of: provider(
            folders: [MediaDirectoryConfig(path: "/discs", group: "psx")],
            picked: [PickedConsole(key: "psx", sourceEmulatorIDs: [])],
            fs: fs
        ))
        XCTAssertEqual(Set(listed), ["psx/Final Fantasy IX (Disc 1)", "psx/Harry Potter"])
    }

    func testLaunchPassesCoreGameAndPerConsoleSaves() {
        cores.installed = ["nestopia"]
        XCTAssertTrue(provider().launcher.launch(nesGame, lightGuns: false))
        XCTAssertEqual(process.arguments, [
            "--core", "/cores/nestopia_libretro.dylib",
            "--game", "/games/Tetris.zip",
            "--saves", "/support/Player/Saves/nes",
            "--states", "/support/Player/States/nes",
            "--system", "/support/Player/System",
            "--console", "nes",
            "--players", "4",
        ])
    }

    func testThePlayerIsToldHowManyCanPlay() {
        func count(_ console: String, _ players: Int?) -> String? {
            cores.installed = Set(LibretroSystem.all.map(\.core.name))
            let game = GameDefinition.fixture(title: "Game", emulatorID: BackendID.libretro, consoleKey: console)
                .filling(from: GameMetadata(players: players))
            XCTAssertTrue(provider().launcher.launch(game, lightGuns: false))
            let arguments = process.arguments ?? []
            return arguments.firstIndex(of: "--players").map { arguments[$0 + 1] }
        }
        XCTAssertEqual(count("n64", nil), "4", "as many as there is room for")
        XCTAssertEqual(count("n64", 1), "4", "the console's, not the game's")
        XCTAssertEqual(count("psx", 2), "8")
        XCTAssertEqual(count("arcade", 2), "2", "no console")
    }

    func testThePlayerIsToldHowTheMultitapGoesIn() {
        cores.installed = Set(LibretroSystem.all.map(\.core.name))
        func multitaps(_ console: String, _ players: Int? = nil, limit: Int? = nil, gun: Bool = false) -> [String] {
            let game = GameDefinition(
                shortName: "game", title: "Game", year: "", publisher: "", systemKey: console, systemTitle: console,
                emulatorID: BackendID.libretro, mediaURL: URL(fileURLWithPath: "/games/game.chd"),
                isLightGun: gun, players: players, playerLimit: limit
            )
            XCTAssertTrue(provider().launcher.launch(game, lightGuns: false))
            let arguments = process.arguments ?? []
            return zip(arguments, arguments.dropFirst()).filter { $0.0 == "--multitap" }.map(\.1)
        }
        XCTAssertEqual(multitaps("psx", 4), [
            "3:2=517;3=517;4=517;beetle_psx_hw_enable_multitap_port1=enabled",
            "6:5=517;6=517;7=517;beetle_psx_hw_enable_multitap_port2=enabled",
        ])
        XCTAssertEqual(multitaps("snes"), ["3:1=257"], "nobody knows")
        XCTAssertEqual(multitaps("psx", 2).count, 2, "metadata is often wrong")
        XCTAssertEqual(multitaps("psx", limit: 2), ["off"], "it can stop such a game from working")
        XCTAssertEqual(multitaps("ps2", 4, gun: true), ["off"])
        XCTAssertEqual(multitaps("genesis", 4), ["off"], "only on request")
        XCTAssertEqual(multitaps("nes", 4), [], "the core sees to it")
    }

    // MARK: - Arcade

    private struct Sets: ArcadeSetsSource {
        var known = ArcadeSets()
        func sets() async -> ArcadeSets { known }
    }

    private func arcade(_ known: ArcadeSets, files: [String]) -> LibretroProvider {
        let fs = FakeFS()
        files.forEach { fs.addFile("/sets/\($0)") }
        fs.addDir("/sets")
        return provider(
            folders: [MediaDirectoryConfig(path: "/sets", group: "arcade")],
            scanners: ["arcade": ArcadeGameScannerImpl(
                label: "test", mediaScanner: MediaScannerImpl(fs: fs), sources: [Sets(), Sets(known: known)]
            )]
        )
    }

    private func machine(_ name: String, _ title: String, cloneOf: String? = nil, bios: Bool = false, gun: Bool = false) -> MachineMetadata {
        MachineMetadata(
            name: name, description: title, year: "1997", manufacturer: "Sega", sourceFile: nil, runnable: !bios, lightgun: gun,
            isBios: bios, cloneOf: cloneOf, category: nil, controls: gun ? ["lightgun"] : ["joy8way"], buttons: 2, players: 2
        )
    }

    func testArcadeSetsListAsMAMEListsThem() async throws {
        let known = ArcadeSets(
            machines: Dictionary(uniqueKeysWithValues: [
                machine("hotd", "The House of the Dead (Rev A)", gun: true),
                machine("sf2ce", "Street Fighter II': Champion Edition (World)"),
                machine("sf2ceua", "Street Fighter II': Champion Edition (USA)", cloneOf: "sf2ce"),
                machine("neogeo", "Neo-Geo", bios: true),
            ].map { ($0.name, $0) }),
            categories: ["hotd": "Shooter / Gun"]
        )
        // namco51 is a device, which MAME's list of machines leaves out.
        let provider = arcade(known, files: ["hotd(1).zip", "neogeo.zip", "sf2ceua.zip", "namco51.zip"])
        let games = await withCheckedContinuation { continuation in provider.loadGames { continuation.resume(returning: $0) } }

        XCTAssertEqual(games.map(\.shortName), ["arcade/hotd", "arcade/sf2ceua"])
        XCTAssertEqual(games.map(\.launchName), ["hotd", "sf2ceua"])
        XCTAssertEqual(games.map(\.consoleKey), ["arcade", "arcade"])
        XCTAssertEqual(games.map(\.isLightGun), [true, false])
        XCTAssertEqual(games[0].genre, "Shooter / Gun")
        XCTAssertEqual(games[1].cloneOf, "sf2ce")
        XCTAssertEqual(games[1].cloneOfTitle, "Street Fighter II': Champion Edition (World)")
        XCTAssertEqual(games[1].controls, ["joy8way"])
        XCTAssertEqual(cores.requested, ["mame"])
    }

    func testArcadeSetsListByNameWhileNothingIsKnown() async {
        let listed = await games(of: arcade(ArcadeSets(), files: ["hotd.zip"]))
        XCTAssertEqual(listed, ["arcade/hotd"])
    }

    func testArcadeLaunchNamesTheSetAndEveryFolderItMayNeed() throws {
        cores.installed = ["mame"]
        let provider = provider(folders: [
            MediaDirectoryConfig(path: "/share/roms", group: "arcade"), MediaDirectoryConfig(path: "/md", group: "genesis"),
        ])
        let launcher = try XCTUnwrap(provider.launcher as? CoinAcceptingLauncher)
        let game = GameDefinition.fixture(
            shortName: "arcade/hotd", emulatorID: BackendID.libretro, mediaPath: "/share/roms/hotd.zip", launchName: "hotd", consoleKey: "arcade", isLightGun: true
        )
        XCTAssertTrue(launcher.acceptsCoins(for: game))
        XCTAssertFalse(launcher.acceptsCoins(for: nesGame))
        XCTAssertTrue(launcher.launch(game, lightGuns: true, credits: 2))

        let arguments = process.arguments ?? []
        func values(_ option: String) -> [String] {
            zip(arguments, arguments.dropFirst()).filter { $0.0 == option }.map(\.1)
        }
        let storage = ConsoleStorage(paths: paths)
        XCTAssertEqual(values("--set"), ["hotd"])
        XCTAssertEqual(values("--set-folder"), [
            "/share/roms", storage.games(of: "arcade").path, storage.support(of: "arcade").path, storage.support(of: "neogeo").path,
        ])
        XCTAssertEqual(values("--saves"), ["/support/Player/Saves/arcade"], "nothing is written beside the sets")
        XCTAssertEqual(values("--coins"), ["2"])
        XCTAssertTrue(arguments.contains("--guns"))
        XCTAssertTrue(values("--option").contains("mame_lightgun_mode=lightgun"))
        // The next game is not paid for.
        XCTAssertTrue(launcher.launch(game, lightGuns: true))
        XCTAssertEqual(values("--coins"), ["2"], "read before")
        XCTAssertEqual(process.arguments?.contains("--coins"), false)
    }

    func testLinkedCabinetLaunchesWithItsCoreAndCable() throws {
        let game = GameDefinition.linkedCabinetFixture
        try XCTSkipIf(LinkedCabinet.cabinet(for: game) == nil, "no core for this Mac")
        let linked = game.playedLinked()
        let launcher = provider().launcher
        cores.installed = ["mame"]
        XCTAssertFalse(launcher.launch(linked, lightGuns: true))
        XCTAssertEqual(cores.requested, ["namcos23"])
        cores.installed = ["mame", "namcos23"]
        XCTAssertTrue(launcher.launch(linked, lightGuns: true))
        let arguments = (process.arguments ?? []).joined(separator: " ")
        XCTAssertTrue(arguments.contains("--linked :JVS_PLAYER1=16384 --cabinet twin_shooter"), arguments)
        XCTAssertTrue(arguments.contains("namcos23"), arguments)

        XCTAssertTrue(launcher.launch(game, lightGuns: true))
        XCTAssertEqual(process.arguments?.contains("--linked"), false)
    }

    func testAGameOfAnotherCoreLaunchesFromItsDiscWithThatCoresOptions() throws {
        let game = GameDefinition.fixture(
            shortName: "arcade/outr2", emulatorID: BackendID.libretro, mediaPath: "/share/roms/outr2.zip",
            launchName: "outr2", consoleKey: "arcade"
        )
        try XCTSkipIf(LinkedCabinet.cabinet(for: game) == nil, "no core for this Mac")
        let launcher = provider().launcher
        cores.installed = ["xemu_chihiro"]
        for isLinked in [true, false] {
            XCTAssertTrue(launcher.launch(isLinked ? game.playedLinked() : game, lightGuns: false))
            let arguments = (process.arguments ?? []).joined(separator: " ")
            XCTAssertTrue(arguments.contains("--set outr2"), arguments)
            XCTAssertTrue(arguments.contains("--set-disc"), arguments)
            XCTAssertTrue(arguments.contains("xemu_renderer=opengl"), arguments)
            XCTAssertFalse(arguments.contains("mame_"), arguments)
            XCTAssertEqual(arguments.contains("--linked-options"), isLinked, arguments)
        }
    }

    func testAsksOnlyTheCoresOfConsolesItRuns() async {
        let nes = LibretroSystem.standard.filter { $0.console.key == "nes" }
        let listed = await games(of: provider(files: ["a.nes", "b.sfc"], systems: nes))
        XCTAssertEqual(listed, ["nes/a"])
        XCTAssertEqual(cores.requested, ["nestopia"])
    }

    func testStoredExtraArgumentsAreNotPassed() {
        cores.installed = ["nestopia"]
        for lightGuns in [false, true] {
            XCTAssertTrue(provider(extraArgs: ["-fullscreen"]).launcher.launch(nesGame, lightGuns: lightGuns))
            XCTAssertEqual(process.arguments?.contains("-fullscreen"), false)
        }
        XCTAssertEqual(
            EmulatorBackend.all.filter { !$0.takesExtraArguments }.map(\.id), [BackendID.libretro],
            "every installed emulator keeps them, MAME included"
        )
    }

    private func gunArguments(console: String, title: String, isLightGun: Bool = true) -> [String] {
        cores.installed = Set(LibretroSystem.all.map(\.core.name))
        let game = GameDefinition.fixture(
            title: title,
            emulatorID: BackendID.libretro,
            consoleKey: console,
            isLightGun: isLightGun
        )
        XCTAssertTrue(provider().launcher.launch(game, lightGuns: true))
        // What the buttons do has a test of its own.
        let arguments = Array(process.arguments?.dropFirst(14) ?? [])
        return arguments.firstIndex(of: "--gun-button").map { Array(arguments[..<$0]) } ?? arguments
    }

    func testEachConsoleGetsItsOwnGun() {
        XCTAssertEqual(gunArguments(console: "nes", title: "Duck Hunt"), [
            "--guns", "--zapper", "--device", "1=262", "--option", "nestopia_show_crosshair=disabled",
        ])
        XCTAssertEqual(gunArguments(console: "snes", title: "Battle Clash"), [
            "--guns", "--device", "1=260", "--option", "snes9x_superscope_crosshair=0",
        ])
        XCTAssertEqual(gunArguments(console: "snes", title: "Lethal Enforcers").prefix(5), [
            "--guns", "--device", "1=516", "--device", "2=772",
        ])
        XCTAssertEqual(gunArguments(console: "genesis", title: "T2 - The Arcade Game"), ["--guns", "--device", "1=516"])
        XCTAssertEqual(gunArguments(console: "genesis", title: "Lethal Enforcers II"), ["--guns", "--device", "1=772"])
        XCTAssertEqual(gunArguments(console: "gb", title: "Anything"), [])
    }

    func testOtherGamesKeepBothPadsInCabinetMode() {
        XCTAssertEqual(gunArguments(console: "nes", title: "Contra", isLightGun: false), [])
    }

    func testGunCatalogTellsTheTwoTerminatorsApart() {
        XCTAssertTrue(LightGunCatalog.isLightGun(consoleKey: "snes", title: "T2 - The Arcade Game"))
        XCTAssertFalse(LightGunCatalog.isLightGun(consoleKey: "snes", title: "Terminator 2 - Judgment Day"))
    }

    func testMissingCoreBlocksTheLaunchAndIsFetched() throws {
        let launcher = try XCTUnwrap(provider().launcher as? LaunchReadinessChecking)
        XCTAssertEqual(
            launcher.launchProblem(for: nesGame),
            "Downloading the Nestopia core for NES games. Try again in a moment."
        )
        XCTAssertEqual(cores.requested, ["nestopia"])
        XCTAssertFalse(launcher.launch(nesGame, lightGuns: false))
        XCTAssertNil(process.arguments)

        cores.failures = ["nestopia": "offline"]
        XCTAssertEqual(
            launcher.launchProblem(for: nesGame),
            "The Nestopia core could not be downloaded (offline). Trying again now."
        )
    }

    func testBuiltInPlayerIsDetectedWhereverOmniEmuIs() throws {
        let fs = FakeFS()
        let application = URL(fileURLWithPath: "/Apps/OmniEmu.app", isDirectory: true)
        let player = "/Apps/OmniEmu.app/Contents/Helpers/OmniEmuPlayer.app/Contents/MacOS/OmniEmuPlayer"
        fs.addFile(player)
        fs.executablePaths.insert(player)
        let detected = EmulatorDetector.detect(
            fs: fs,
            home: URL(fileURLWithPath: "/fake/home"),
            application: application
        )
        XCTAssertEqual(detected.map(\.id), [BackendID.libretro])
        XCTAssertEqual(detected.first?.executable, player)
        // This test runs inside OmniEmu, so the bundle must hold the player.
        let own = EmulatorBackend.libretro.executable(in: Bundle.main.bundleURL)
        XCTAssertTrue(RealDisk.files.isExecutableFile(atPath: try XCTUnwrap(own)))
    }
}

@MainActor
final class LibretroCoreStoreTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private struct Downloader: FileDownloading {
        let response: HTTPResponse
        func download(_ url: URL, to destination: URL) async -> HTTPResponse { response }
    }

    private struct Extractor: ZipExtracting {
        let fs: FileSystem

        func extract(member: String, from archive: URL, into directory: URL) async throws -> URL {
            try fs.createDirectory(at: directory, withIntermediateDirectories: true)
            // unzip takes "Folder/*" for every file in the folder.
            let file = directory.appendingPathComponent(member.replacingOccurrences(of: "*", with: "font.zim"))
            try fs.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fs.writeData(Data("core".utf8), to: file, options: [])
            return directory.appendingPathComponent(member)
        }
    }

    private let core = LibretroCoreID.nestopia
    private var directory = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        directory = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try fs.removeItem(at: directory)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testInstallsACore() async throws {
        let store = LibretroCoreStoreImpl(directory: directory, systemDirectory: directory, files: fs, downloader: Downloader(response: .ok(Data())), extractor: Extractor(fs: fs))
        XCTAssertNil(store.installedCore(core))
        var changes: [Bool] = []
        store.addObserver { [core, unowned store] in changes.append(store.isInstalling(core)) }
        store.install(core)
        try await waitUntil { changes.count == 2 }
        XCTAssertEqual(changes, [true, false])
        XCTAssertEqual(store.installedCore(core)?.lastPathComponent, "nestopia_libretro.dylib")
        XCTAssertNil(store.failure(of: core))
    }

    func testInstallsTheCoresSupportFilesFirst() async throws {
        let ppsspp = LibretroCoreID.ppsspp
        let system = directory.appendingPathComponent("System")
        let store = LibretroCoreStoreImpl(directory: directory, systemDirectory: system, files: fs, downloader: Downloader(response: .ok(Data())), extractor: Extractor(fs: fs))
        store.install(ppsspp)
        try await waitUntil { store.installedCore(ppsspp) != nil }
        XCTAssertTrue(fs.fileExists(atPath: system.appendingPathComponent("PPSSPP/font.zim").path))
    }

    func testInstallsTheLibrariesACoreBringsBesideIt() async throws {
        let xemu = LibretroCoreID.xemuChihiro
        let system = directory.appendingPathComponent("System")
        let store = LibretroCoreStoreImpl(directory: directory, systemDirectory: system, files: fs, downloader: Downloader(response: .ok(Data())), extractor: Extractor(fs: fs))
        store.install(xemu)
        try await waitUntil { store.installedCore(xemu) != nil }
        XCTAssertTrue(fs.fileExists(atPath: directory.appendingPathComponent("xemu_chihiro_libretro_libs/font.zim").path))
    }

    func testFailedDownloadIsReported() async throws {
        let store = LibretroCoreStoreImpl(directory: directory, systemDirectory: directory, files: fs, downloader: Downloader(response: .status(503)), extractor: Extractor(fs: fs))
        store.install(core)
        try await waitUntil { store.failure(of: core) != nil }
        XCTAssertNil(store.installedCore(core))
        XCTAssertTrue(store.failure(of: core)?.contains("503") ?? false)
    }
}

@MainActor
private final class Sender: PlayerCommandSending {
    var sent: [String] = []
    func send(_ command: PlayerCommand, to pid: Int32) { sent.append("\(command) \(pid)") }
}

@MainActor
final class LibretroGameControlTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private let sender = Sender()
    private let folders = LibretroPlayerFolders(paths: AppPaths(
        supportDirectory: URL(fileURLWithPath: "/support", isDirectory: true),
        cacheDirectory: URL(fileURLWithPath: "/cache", isDirectory: true)
    ))
    private let game = GameDefinition.fixture(emulatorID: BackendID.libretro, mediaPath: "/games/Zelda.nes", consoleKey: "nes")

    func testLoadStateIsOfferedOnceThereIsOne() {
        let fs = FakeFS()
        let control = LibretroGameControlImpl(folders: folders, sender: sender, fs: fs)
        XCTAssertEqual(control.actions(for: game), [.saveState, .reset])
        fs.addFile("/support/Player/States/nes/Zelda.state")
        XCTAssertEqual(control.actions(for: game), [.saveState, .loadState, .reset])
        XCTAssertEqual(control.actions(for: .fixture(emulatorID: BackendID.mame)), [])
        control.perform(.loadState, on: game, pid: 7)
        XCTAssertEqual(sender.sent, ["loadState 7"])
    }

    func testSuspendAsksThePlayerAndResumesOnlyWithAState() {
        let backend = LibretroSuspendBackendImpl(folders: folders, sender: sender, finder: SavedStateFinderImpl(files: fs))
        XCTAssertEqual(backend.prepareForLaunch(of: game, resuming: nil), [])
        XCTAssertEqual(backend.prepareForLaunch(of: game, resuming: URL(fileURLWithPath: "/s")), ["--resume"])
        backend.requestSuspend(game, pid: 7)
        XCTAssertEqual(sender.sent, ["suspend 7"])
    }

    func testCommandsReachTheAddressedProcessOnly() async throws {
        var received: [PlayerCommand] = []
        let receiver = PlayerCommandReceiver(pid: 999_001, center: .default()) { received.append($0) }
        PlayerCommand.reset.send(to: 999_002, through: .default())
        PlayerCommand.saveState.send(to: 999_001, through: .default())
        for _ in 0 ..< 300 where received.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(received, [.saveState])
        withExtendedLifetime(receiver) {}
    }
}
