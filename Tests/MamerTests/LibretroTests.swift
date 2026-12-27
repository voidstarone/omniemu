import PlayerControl
import XCTest
@testable import mamer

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
    func collect(for system: LibretroSystem, near directories: [URL]) {}
}

private struct StubZips: ZipDirectoryReading {
    var members: [String: [ZipMember]] = [:]
    func members(ofArchive url: URL) -> [ZipMember]? { members[url.lastPathComponent] }
}

private func member(_ path: String..., size: UInt64) -> ZipMember {
    ZipMember(path: path, size: size, crc32: 0)
}

final class LibretroGameIdentifierTests: XCTestCase {
    private func console(_ name: String, size: UInt64? = nil, zip: [ZipMember]? = nil, group: String? = nil, optional: [String] = []) -> String? {
        let identifier = LibretroGameIdentifierImpl(
            zipReader: StubZips(members: zip.map { [name: $0] } ?? [:]),
            fileSize: { _ in size }
        )
        return identifier.system(
            of: URL(fileURLWithPath: "/g/\(name)"),
            group: group,
            among: LibretroSystem.enabled(optionalConsoles: optional)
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
        let all = LibretroSystem.optional.map(\.console.key)
        XCTAssertNil(console("psp/a.iso"))
        XCTAssertEqual(console("psp/A/a.iso", optional: all), "psp")
        XCTAssertEqual(console("Sega Saturn/a.chd", optional: all), "saturn")
        XCTAssertEqual(console("x/a.chd", group: "psx", optional: all), "psx")
        XCTAssertNil(console("saturn/a.chd", optional: ["psx"]), "a console the player was not picked for")
        XCTAssertNil(console("ps2/a.iso", optional: all))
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
        picked: [PickedConsole] = []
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
                executable: "/fake/MamerPlayer",
                mediaDirectories: folders + [MediaDirectoryConfig(path: "/games")]
            ),
            folders: LibretroPlayerFolders(paths: paths),
            cores: cores,
            firmware: firmware,
            fs: fs,
            pickedConsoles: picked,
            identifier: LibretroGameIdentifierImpl(zipReader: zips, fileSize: { _ in nil }),
            processLauncher: process
        )
    }

    private var nesGame: GameDefinition {
        .fixture(emulatorID: BackendID.libretro, mediaPath: "/games/Tetris.zip", consoleKey: "nes")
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
        let gunCon = ["--guns", "--gun-start-is-b", "--device", "0=260", "--device", "1=260"] + options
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
        XCTAssertEqual(gunArguments(console: "psx", title: "Tekken 3", isLightGun: false), [
            "--device", "0=517", "--device", "1=517", "--option", "beetle_psx_hw_analog_toggle=enabled",
        ])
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

    func testLaunchPassesCoreGameAndPerConsoleSaves() {
        cores.installed = ["nestopia"]
        XCTAssertTrue(provider().launcher.launch(nesGame, lightGuns: false))
        XCTAssertEqual(process.arguments, [
            "--core", "/cores/nestopia_libretro.dylib",
            "--game", "/games/Tetris.zip",
            "--saves", "/support/Player/Saves/nes",
            "--states", "/support/Player/States/nes",
            "--system", "/support/Player/System",
        ])
    }

    private func gunArguments(console: String, title: String, isLightGun: Bool = true) -> [String] {
        cores.installed = Set((LibretroSystem.standard + LibretroSystem.optional).map(\.core.name))
        let game = GameDefinition.fixture(
            title: title,
            emulatorID: BackendID.libretro,
            consoleKey: console,
            isLightGun: isLightGun
        )
        XCTAssertTrue(provider().launcher.launch(game, lightGuns: true))
        return Array(process.arguments?.dropFirst(10) ?? [])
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

    func testBuiltInPlayerIsDetectedWhereverMamerIs() {
        let fs = FakeFS()
        let player = "/Apps/Mamer.app/Contents/Helpers/MamerPlayer.app/Contents/MacOS/MamerPlayer"
        fs.addFile(player)
        fs.executablePaths.insert(player)
        let detected = EmulatorDetector.detect(
            fs: fs,
            home: URL(fileURLWithPath: "/fake/home"),
            builtInPlayer: URL(fileURLWithPath: player)
        )
        XCTAssertEqual(detected.map(\.id), [BackendID.libretro])
        XCTAssertEqual(detected.first?.executable, player)
        // This test runs inside Mamer, so the bundle must hold the player.
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: EmulatorDetector.builtInPlayer.path))
    }
}

@MainActor
final class LibretroCoreStoreTests: XCTestCase {
    private struct Downloader: FileDownloading {
        let response: HTTPResponse
        func download(_ url: URL, to destination: URL) async -> HTTPResponse { response }
    }

    private struct Extractor: ZipExtracting {
        func extract(member: String, from archive: URL, into directory: URL) async throws -> URL {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // unzip takes "Folder/*" for every file in the folder.
            let file = directory.appendingPathComponent(member.replacingOccurrences(of: "*", with: "font.zim"))
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("core".utf8).write(to: file)
            return directory.appendingPathComponent(member)
        }
    }

    private let core = LibretroCoreID(name: "nestopia", displayName: "Nestopia")
    private var directory = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testInstallsACore() async throws {
        let store = LibretroCoreStoreImpl(directory: directory, systemDirectory: directory, downloader: Downloader(response: .ok(Data())), extractor: Extractor())
        XCTAssertNil(store.installedCore(core))
        store.install(core)
        try await waitUntil { store.installedCore(core) != nil }
        XCTAssertEqual(store.installedCore(core)?.lastPathComponent, "nestopia_libretro.dylib")
        XCTAssertNil(store.failure(of: core))
    }

    func testInstallsTheCoresSupportFilesFirst() async throws {
        let ppsspp = LibretroCoreID(name: "ppsspp", displayName: "PPSSPP", supportFolder: "PPSSPP")
        let system = directory.appendingPathComponent("System")
        let store = LibretroCoreStoreImpl(directory: directory, systemDirectory: system, downloader: Downloader(response: .ok(Data())), extractor: Extractor())
        store.install(ppsspp)
        try await waitUntil { store.installedCore(ppsspp) != nil }
        XCTAssertTrue(FileManager.default.fileExists(atPath: system.appendingPathComponent("PPSSPP/font.zim").path))
    }

    func testFailedDownloadIsReported() async throws {
        let store = LibretroCoreStoreImpl(directory: directory, systemDirectory: directory, downloader: Downloader(response: .status(503)), extractor: Extractor())
        store.install(core)
        try await waitUntil { store.failure(of: core) != nil }
        XCTAssertNil(store.installedCore(core))
        XCTAssertTrue(store.failure(of: core)?.contains("503") ?? false)
    }
}

@MainActor
final class LibretroGameControlTests: XCTestCase {
    private final class Sender: PlayerCommandSending {
        var sent: [String] = []
        func send(_ command: PlayerCommand, to pid: Int32) { sent.append("\(command) \(pid)") }
    }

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
        let backend = LibretroSuspendBackendImpl(folders: folders, sender: sender)
        XCTAssertEqual(backend.prepareForLaunch(of: game, resuming: nil), [])
        XCTAssertEqual(backend.prepareForLaunch(of: game, resuming: URL(fileURLWithPath: "/s")), ["--resume"])
        backend.requestSuspend(game, pid: 7)
        XCTAssertEqual(sender.sent, ["suspend 7"])
    }

    func testCommandsReachTheAddressedProcessOnly() async throws {
        var received: [PlayerCommand] = []
        let receiver = PlayerCommandReceiver(pid: 999_001) { received.append($0) }
        PlayerCommand.reset.send(to: 999_002)
        PlayerCommand.saveState.send(to: 999_001)
        for _ in 0 ..< 300 where received.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(received, [.saveState])
        withExtendedLifetime(receiver) {}
    }
}
