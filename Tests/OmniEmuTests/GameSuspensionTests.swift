import XCTest
@testable import OmniEmu

@MainActor
final class GameSuspensionTests: XCTestCase {
    private let fs = FakeFS()
    private static let support = "/home/Library/Application Support"
    private static let duckSettings = support + "/DuckStation/settings.ini"

    private final class FakeFinder: SavedStateFinding, @unchecked Sendable {
        var names: [String] = []
        private(set) var directory: URL?
        func newestFile(in directory: URL, since date: Date, where matches: (String) -> Bool) -> URL? {
            self.directory = directory
            return names.first(where: matches).map { directory.appendingPathComponent($0) }
        }
    }

    private final class FakeQuitter: EmulatorQuitting {
        var quits: [Int32] = []
        func quit(pid: Int32, by method: EmulatorQuitMethod) { quits.append(pid) }
    }

    private final class FakeProcessLauncher: ProcessLaunching {
        var isRunning = false
        var launchedPID: Int32? = 1234
        var lastArguments: [String] = []
        var lastEnvironment: [String: String]?
        private var onTermination: (@MainActor () -> Void)?
        var launchResult = true

        func launch(
            executable: URL,
            arguments: [String],
            workingDirectory: URL?,
            environment: [String: String]?,
            label: String,
            onTermination: @escaping @MainActor () -> Void,
            onFailure: @escaping @MainActor (Error) -> Void
        ) -> Bool {
            self.isRunning = true
            self.lastArguments = arguments
            self.lastEnvironment = environment
            self.onTermination = onTermination
            return launchResult
        }

        func terminate() {
            isRunning = false
            onTermination?()
        }
    }

    private let finder = FakeFinder()
    private let quitter = FakeQuitter()
    private let paths = AppPaths(
        supportDirectory: URL(fileURLWithPath: "/omniemu"),
        cacheDirectory: URL(fileURLWithPath: "/omniemu-cache")
    )
    private lazy var settings = TemporaryEmulatorSettings(paths: paths, fs: fs)
    private lazy var mame = MAMESuspendBackendImpl(
        executable: URL(fileURLWithPath: "/emu/mame"), fs: fs, finder: finder
    )

    private func suspension() -> GameSuspensionImpl {
        var backends: [String: GameSuspendBackend] = Dictionary(
            uniqueKeysWithValues: EmulatorBackend.all.compactMap { backend in backend.resumeState.map { (backend.id, $0) } }
        ).mapValues {
            SettingsSuspendBackendImpl(
                format: $0,
                temporarySettings: settings,
                support: URL(fileURLWithPath: Self.support, isDirectory: true),
                fs: fs,
                finder: finder,
                quitter: quitter
            )
        }
        backends[BackendID.mame] = mame
        return GameSuspensionImpl(backends: backends, store: SuspendedGameStore(paths: paths, fs: fs))
    }

    // MARK: - Settings

    func testSettingEditsKeepTheRestOfTheFile() {
        let text = "[Main]\nA = 1\nB = 2\n\n[Other]\nA = 9\n"
        let setting = EmulatorSetting(section: "Main", key: "A", value: "5")
        XCTAssertEqual(setting.applied(to: text), "[Main]\nA = 5\nB = 2\n\n[Other]\nA = 9\n")
        XCTAssertEqual(EmulatorSetting(section: "Main", key: "A").applied(to: text), "[Main]\nB = 2\n\n[Other]\nA = 9\n")
        XCTAssertEqual(EmulatorSetting(key: "x", value: "\"1\"").applied(to: "a = \"b\"\n"), "a = \"b\"\nx = \"1\"\n")
        XCTAssertEqual(
            EmulatorSetting(section: "Main", key: "C", value: "3").applied(to: "[Main]\r\nA = 1\r\n\r\n\r\n[Other]\r\n"),
            "[Main]\r\nA = 1\r\nC = 3\r\n\r\n\r\n[Other]\r\n"
        )
        XCTAssertEqual(EmulatorSetting(section: "New", key: "C", value: "3").applied(to: text), text + "\n[New]\nC = 3\n")
    }

    func testSettingsReturnAfterTheGameEvenIfOmniEmuQuitFirst() {
        let original = "[Main]\nConfirmPowerOff = true\nSaveStateOnExit = false\n"
        fs.write(Self.duckSettings, original)
        let duck = GameDefinition.fixture(emulatorID: BackendID.duckStation)
        _ = suspension().prepareForLaunch(of: duck)
        XCTAssertEqual(
            fs.string(atPath: Self.duckSettings),
            "[Main]\nConfirmPowerOff = false\nSaveStateOnExit = true\n"
        )
        TemporaryEmulatorSettings(paths: paths, fs: fs).restore()
        XCTAssertEqual(fs.string(atPath: Self.duckSettings), original)
    }

    func testAChangeTheUserMadeDuringTheGameStays() {
        fs.write(Self.duckSettings, "[Main]\nEmulationSpeed = 1\n")
        let games = suspension()
        let duck = GameDefinition.fixture(emulatorID: BackendID.duckStation)
        _ = games.prepareForLaunch(of: duck)
        fs.write(Self.duckSettings, "[Main]\nConfirmPowerOff = maybe\nSaveStateOnExit = true\nEmulationSpeed = 2\n")
        games.launchEnded(duck)
        XCTAssertEqual(fs.string(atPath: Self.duckSettings), "[Main]\nConfirmPowerOff = maybe\nEmulationSpeed = 2\n")
    }

    // MARK: - Suspend and continue

    func testDuckStationContinuesOnceFromTheStateItWrote() {
        fs.write(Self.duckSettings, "[Main]\nA = 1\n[Folders]\nSaveStates = states\n")
        finder.names = ["SLUS-1_3.sav", "SLUS-1_resume.sav"]
        let games = suspension()
        let duck = GameDefinition.fixture(emulatorID: BackendID.duckStation)
        XCTAssertEqual(games.prepareForLaunch(of: duck), [])
        XCTAssertTrue(games.canSuspend(duck))
        games.requestSuspend(duck, pid: 7)
        XCTAssertEqual(quitter.quits, [7])
        games.launchEnded(duck)
        XCTAssertFalse(games.canSuspend(duck))
        XCTAssertTrue(games.gameEnded(duck, suspendRequestedAt: Date()))

        let state = Self.support + "/DuckStation/states/SLUS-1_resume.sav"
        fs.addFile(state)
        // A new instance: the reference survives quitting OmniEmu.
        let later = suspension()
        XCTAssertEqual(later.prepareForLaunch(of: duck), ["-statefile", state])
        later.launchEnded(duck)
        XCTAssertFalse(later.gameEnded(duck, suspendRequestedAt: nil))
        XCTAssertEqual(later.prepareForLaunch(of: duck), [])
        XCTAssertTrue(fs.fileExists(atPath: state))
    }

    func testRetroArch() {
        let settings = Self.support + "/RetroArch/config/retroarch.cfg"
        fs.write(settings, "savestate_auto_load = \"false\"\nsavestate_directory = \"/states\"\n")
        let info = Self.support + "/RetroArch/info/x_libretro.info"
        fs.write(info, "savestate = \"true\"\n")
        let game = GameDefinition.fixture(
            emulatorID: BackendID.retroArch, mediaPath: "/roms/Zelda.sfc", launchHints: ["core": "/cores/x_libretro.dylib"]
        )
        finder.names = ["Zelda.state1", "Zelda.state.auto"]
        let games = suspension()
        _ = games.prepareForLaunch(of: game)
        XCTAssertTrue(fs.string(atPath: settings)?.contains("savestate_auto_load = \"false\"") == true)
        XCTAssertTrue(games.canSuspend(game))
        XCTAssertTrue(games.gameEnded(game, suspendRequestedAt: Date()))
        XCTAssertEqual(finder.directory?.path, "/states")

        fs.addFile("/states/Zelda.state.auto")
        XCTAssertEqual(games.prepareForLaunch(of: game), [])
        XCTAssertTrue(fs.string(atPath: settings)?.contains("savestate_auto_load = \"true\"") == true)
        fs.write(info, "savestate = \"false\"\n")
        XCTAssertFalse(games.canSuspend(game))
    }

    func testUnsupportedEmulatorsAndMissingSettings() {
        let games = suspension()
        for id in [BackendID.rpcs3, BackendID.dosboxStaging, BackendID.pcsx2] {
            let game = GameDefinition.fixture(emulatorID: id)
            _ = games.prepareForLaunch(of: game)
            XCTAssertFalse(games.canSuspend(game), id)
        }
        XCTAssertNil(fs.string(atPath: Self.support + "/PCSX2/inis/PCSX2.ini"))
    }

    // MARK: - MAME

    func testMAMEScriptReachesTheLaunchWithTheCoins() throws {
        fs.write("/emu/mame.ini", "state_directory           states\n")
        let games = suspension()
        let process = FakeProcessLauncher()
        let launcher = MAMELauncher(
            executable: "/emu/mame", resuming: games, suspendScripting: mame, wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:], fileSystem: fs
        )
        let game = GameDefinition.fixture(shortName: "galaga", consoleKey: MAMELauncher.arcadeConsoleKey)
        XCTAssertTrue(launcher.launch(game, lightGuns: false, credits: 2))
        let index = try XCTUnwrap(process.lastArguments.firstIndex(of: "-autoboot_script"))
        let script = try XCTUnwrap(fs.string(atPath: process.lastArguments[index + 1]))
        XCTAssertTrue(script.contains("machine:save(\"omniemu-galaga\")"))
        XCTAssertFalse(script.contains("machine:load"))
        XCTAssertTrue(script.contains("local credits = 2"))

        XCTAssertFalse(games.canSuspend(game), "the script has not reported yet")
        let folder = fs.temporaryDirectory.path + "/" + MAMESuspendBackendImpl.directoryName
        fs.addFile(folder + "/ready")
        XCTAssertTrue(games.canSuspend(game))
        games.requestSuspend(game, pid: 1)
        XCTAssertTrue(fs.fileExists(atPath: folder + "/save-and-quit"))
        launcher.terminate()
        XCTAssertFalse(fs.fileExists(atPath: folder + "/save-and-quit"))

        finder.names = ["omniemu.sta", "omniemu-galaga.sta"]
        XCTAssertTrue(games.gameEnded(game, suspendRequestedAt: Date()))
        XCTAssertEqual(finder.directory?.path, "/emu/states")
        fs.addFile("/emu/states/omniemu-galaga.sta")
        _ = games.prepareForLaunch(of: game)
        XCTAssertTrue(mame.script?.contains("machine:load(\"omniemu-galaga\")") == true)

        let old = URL(fileURLWithPath: "/emu/states/mamer-galaga.sta", isDirectory: false)
        _ = mame.prepareForLaunch(of: game, resuming: old)
        XCTAssertTrue(mame.script?.contains("machine:load(\"mamer-galaga\")") == true, "saved when the app was called Mamer")
    }

    // MARK: - Finding states

    func testFinderTakesOnlyFilesWrittenSinceTheRequest() throws {
        let folder = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fs.removeItem(at: folder) }
        fs.now = Date()
        let nested = folder.appendingPathComponent("game", isDirectory: true)
        try fs.createDirectory(at: nested, withIntermediateDirectories: true)
        let state = nested.appendingPathComponent("a.sta")
        try fs.writeData(Data("x".utf8), to: state, options: [])
        try fs.writeData(Data(), to: nested.appendingPathComponent("empty.sta"), options: [])
        let finder = SavedStateFinderImpl(files: fs)
        let matches: (String) -> Bool = { $0.hasSuffix(".sta") }
        XCTAssertEqual(
            finder.newestFile(in: folder, since: Date().addingTimeInterval(-5), where: matches)?.lastPathComponent, "a.sta"
        )
        XCTAssertNil(finder.newestFile(in: folder, since: Date().addingTimeInterval(60), where: matches))
    }
}
