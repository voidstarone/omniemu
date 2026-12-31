import XCTest
@testable import OmniEmu

@MainActor
final class DolphinPadConfigTests: XCTestCase {
    private struct StubDisc: NintendoDiscReading {
        var settingsName: String? = "RMCP01r1"
        func disc(at url: URL) -> NintendoDisc? {
            NintendoDisc(platform: .wii, gameID: "RMCP01", title: nil, settingsName: settingsName)
        }
    }

    private static let userWiimotes = """
    [Wiimote1]
    Device = SDL/3/PS4 Controller
    Buttons/A = `Thumb L`
    IR/Dead Zone = 12
    IMUGyroscope/Yaw Left = `Gyro Yaw Left`
    Extension = Classic
    [Wiimote2]
    Device = Quartz/0/Keyboard & Mouse
    Buttons/A = `X`
    """

    private let gameFile = "/d/GameSettings/RMCP01r1.ini"
    private let wii = TestPads.game(emulator: BackendID.dolphin, console: "wii")

    private func makeWriter(_ fs: FakeFS, disc: StubDisc = StubDisc()) -> DolphinPadConfigWriter {
        DolphinPadConfigWriter(root: URL(fileURLWithPath: "/d"), fileSystem: fs, discReader: disc)
    }

    private func section(_ name: String, of text: String?) -> [String] {
        INISectionEditor.body(ofSection: name, in: text ?? "") ?? []
    }

    // MARK: - Controllers

    func testEveryChoiceIsKnownToDolphinInputByInput() throws {
        for console in PadEmulator.dolphin.consoleKeys {
            for key in ConsoleControllerCatalog.controllerKeys(forConsoleKey: console) {
                let controller = try XCTUnwrap(DolphinController.all[key], key)
                let inputs = ConsoleInputCatalog.inputs(forConsoleKey: key).map(\.id)
                XCTAssertEqual(Set(inputs).subtracting(controller.inputNames.keys), [], key)
                let names = controller.inputNames.values.joined()
                XCTAssertEqual(names.count, Set(names).count, key)
                // No pad control may start out working two inputs.
                let controls = ConsoleInputCatalog.defaultBindings(forConsoleKey: key).values.joined()
                XCTAssertEqual(controls.count, Set(controls).count, key)
            }
        }
    }

    // MARK: - Profiles

    func testProfileKeepsTheUsersOtherSettingsForTheSamePad() throws {
        let player = TestPads.player(1, TestPads.dualShock4, console: "wii", changes: ["button_a": [.north, .leftStickUp], "shake": []])
        let text = DolphinPadConfigWriter.profile(
            for: player, controller: try XCTUnwrap(DolphinController.all["wii"]), userSettings: Self.userWiimotes
        )
        let profile = section("Profile", of: text)
        XCTAssertEqual(profile.filter { $0.hasPrefix("Device") }, ["Device = SDL/0/PS4 Controller"])
        XCTAssertEqual(profile.filter { $0.hasPrefix("Buttons/A =") }, ["Buttons/A = `Button N` | `Left Y+`"])
        XCTAssertEqual(profile.filter { $0.hasPrefix("Extension") }, ["Extension = Nunchuk"])
        XCTAssertTrue(profile.contains("IR/Dead Zone = 12"))
        XCTAssertTrue(profile.contains("IMUGyroscope/Yaw Left = `Gyro Yaw Left`"))
        XCTAssertTrue(profile.contains("Nunchuk/Stick/Down = `Left Y-`"))
        XCTAssertFalse(profile.contains { $0.hasPrefix("Shake/") })
        // Dolphin reads the other players from the same file.
        XCTAssertEqual(section("Wiimote2", of: text), ["Device = Quartz/0/Keyboard & Mouse", "Buttons/A = `X`"])
    }

    func testTheRemoteHoldingAClassicControllerHasNoButtonsOnThePad() throws {
        let player = TestPads.player(1, TestPads.dualShock4, console: ConsoleControllerCatalog.classicWiiKey)
        let controller = try XCTUnwrap(DolphinController.all[player.controllerKey])
        let profile = section("Profile", of: DolphinPadConfigWriter.profile(
            for: player, controller: controller, userSettings: Self.userWiimotes
        ))
        XCTAssertFalse(profile.contains { $0.hasPrefix("Buttons/") })
        XCTAssertTrue(profile.contains("Classic/Buttons/A = `Button E`"))
        XCTAssertTrue(profile.contains("Extension = Classic"))
    }

    func testSettingsForAnotherPadAreNotCarriedOver() throws {
        let player = TestPads.player(1, TestPads.dualSense, console: ConsoleControllerCatalog.sidewaysWiiRemoteKey)
        let controller = try XCTUnwrap(DolphinController.all[player.controllerKey])
        let profile = section("Profile", of: DolphinPadConfigWriter.profile(
            for: player, controller: controller, userSettings: Self.userWiimotes
        ))
        XCTAssertFalse(profile.contains { $0.hasPrefix("IR/Dead Zone") || $0.hasPrefix("IMUGyroscope") })
        XCTAssertTrue(profile.contains("Options/Sideways Wiimote = True"))
        XCTAssertTrue(profile.contains("Extension = None"))
        XCTAssertTrue(profile.contains("Tilt/Left = `Left X-`"))
    }

    // MARK: - Launch

    func testALaunchLeavesNothingBehind() {
        let fs = FakeFS()
        fs.write("/d/Config/WiimoteNew.ini", Self.userWiimotes)
        let own = "[Core]\nCPUThread = False\n[Controls]\nWiimoteProfile1 = Mine\n"
        fs.write("/d/GameSettings/RMCP01.ini", own)
        let writer = makeWriter(fs)
        writer.installForLaunch(of: wii, players: [
            TestPads.player(1, TestPads.dualShock4, console: "wii"),
            TestPads.player(2, TestPads.dualSense, console: ConsoleControllerCatalog.gameCubeOnWiiKey),
        ])
        let controls = section("Controls", of: fs.string(atPath: gameFile)).filter { !$0.hasPrefix("#") }
        XCTAssertEqual(controls, [
            "WiimoteProfile1 = OmniEmu Player 1", "WiimoteSource0 = 1", "PadType0 = 0",
            "PadProfile2 = OmniEmu Player 2", "PadType1 = 6", "WiimoteSource1 = 0",
        ])
        XCTAssertNotNil(fs.string(atPath: "/d/Config/Profiles/Wiimote/OmniEmu Player 1.ini"))
        XCTAssertNotNil(fs.string(atPath: "/d/Config/Profiles/GCPad/OmniEmu Player 2.ini"))

        writer.removeInstalled()
        XCTAssertFalse(fs.fileExists(atPath: gameFile))
        XCTAssertFalse(fs.fileExists(atPath: "/d/Config/Profiles/Wiimote/OmniEmu Player 1.ini"))
        XCTAssertFalse(fs.fileExists(atPath: "/d/Config/Profiles/GCPad/OmniEmu Player 2.ini"))
        XCTAssertEqual(fs.string(atPath: "/d/GameSettings/RMCP01.ini"), own)
        XCTAssertEqual(fs.string(atPath: "/d/Config/WiimoteNew.ini"), Self.userWiimotes)
    }

    func testAnExistingRevisionFileComesBackAsItWas() {
        let fs = FakeFS()
        let own = "[Controls]\nPadType0 = 8\n[ActionReplay]\n$Cheat\n00000000 00000001\n"
        fs.write(gameFile, own)
        let writer = makeWriter(fs)
        writer.installForLaunch(of: wii, players: [TestPads.player(1, TestPads.dualSense, console: "wii")])
        XCTAssertNotEqual(fs.string(atPath: gameFile), own)
        writer.removeInstalled()
        XCTAssertEqual(fs.string(atPath: gameFile), own)
    }

    /// Dolphin rewrites the file, without comments, when the user edits the
    /// game's properties while it runs. Their edit stays.
    func testLinesAreFoundAgainAfterDolphinRewroteTheFile() {
        let rewritten = """
        [Controls]
        WiimoteProfile1 = OmniEmu Player 1
        WiimoteSource0 = 1
        PadType0 = 0
        [Core]
        CPUThread = False

        """
        XCTAssertEqual(DolphinPadConfigWriter.removingControls(from: rewritten), "[Core]\nCPUThread = False\n")
        let users = "[Controls]\nPadProfile1 = Mine\nPadType0 = 6\n"
        XCTAssertEqual(DolphinPadConfigWriter.removingControls(from: users), users)
    }

    func testWithoutAGameIDOrPlayersNothingIsWritten() {
        let fs = FakeFS()
        let player = TestPads.player(1, TestPads.dualSense, console: "wii")
        makeWriter(fs, disc: StubDisc(settingsName: nil)).installForLaunch(of: wii, players: [player])
        makeWriter(fs).installForLaunch(of: wii, players: [])
        XCTAssertFalse(fs.fileExists(atPath: gameFile))
        XCTAssertFalse(fs.fileExists(atPath: "/d/Config/Profiles/Wiimote/OmniEmu Player 1.ini"))
    }

    func testUserFolderFromTheCommandLine() {
        let home = URL(fileURLWithPath: "/h")
        func folder(_ arguments: [String]) -> String {
            DolphinPadConfigWriter.userDirectory(arguments: arguments, home: home).path
        }
        XCTAssertEqual(folder(["--batch"]), "/h/Library/Application Support/Dolphin")
        XCTAssertEqual(folder(["--batch", "-u", "/x"]), "/x")
        XCTAssertEqual(folder(["--user=/y"]), "/y")
    }

    // MARK: - Provider

    private final class StubLayouts: PadLaunchLayouts {
        func players(for game: GameDefinition, emulator: PadEmulator, executable: String) -> [PlayerPad] {
            [TestPads.player(1, TestPads.dualSense, console: "wii")]
        }
    }

    private final class HeldProcess: ProcessLaunching {
        let isRunning = false
        let launchedPID: Int32? = nil
        private(set) var end: (@MainActor () -> Void)?

        func launch(
            executable: URL, arguments: [String], workingDirectory: URL?, environment: [String: String]?, label: String,
            onTermination: @escaping @MainActor () -> Void, onFailure: @escaping @MainActor (Error) -> Void
        ) -> Bool {
            end = onTermination
            return true
        }

        func terminate() {}
    }

    func testLayoutsLastAsLongAsTheGameAndStayAwayFromGunGames() {
        let fs = FakeFS(), process = HeldProcess()
        let provider = DolphinProvider(
            config: EmulatorConfig(id: BackendID.dolphin, displayName: "Dolphin", executable: "/D", extraArgs: ["-u", "/d"]),
            padConfig: DolphinPadConfigWriter(
                root: URL(fileURLWithPath: "/d"), fileSystem: fs, discReader: StubDisc()
            ),
            mediaScanner: MediaScannerImpl(fs: fs), discReader: StubDisc(),
            padLayouts: StubLayouts(), wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:]
        )
        provider.launcher.launch(wii, lightGuns: false)
        XCTAssertTrue(fs.fileExists(atPath: gameFile))
        process.end?()
        XCTAssertFalse(fs.fileExists(atPath: gameFile))
        // Cabinet mode asks for guns on every game.
        provider.launcher.launch(wii, lightGuns: true)
        XCTAssertTrue(fs.fileExists(atPath: gameFile))
        process.end?()
        let gunGame = TestPads.game(emulator: BackendID.dolphin, console: "wii", isLightGun: true)
        provider.launcher.launch(gunGame, lightGuns: true)
        XCTAssertFalse(fs.fileExists(atPath: gameFile), "guns are set up in Dolphin itself")
    }

    // MARK: - Finder

    func testBuiltInSDLIsStoodInForByAnotherCopy() {
        let candidates = PadFinderImpl.libraryCandidates(executable: "/Applications/Dolphin.app/Contents/MacOS/Dolphin", links: FakeFS())
        XCTAssertEqual(candidates.first, "/Applications/Dolphin.app/Contents/Frameworks/libSDL3.0.dylib")
        XCTAssertTrue(candidates.contains("/Applications/DuckStation.app/Contents/Frameworks/libSDL3.0.dylib"))
    }
}
