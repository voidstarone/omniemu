import XCTest
@testable import OmniEmu

@MainActor
final class WiiRemoteTests: XCTestCase {
    private struct StubRemotes: WiiRemoteFinder {
        var remotes: [AttachedWiiRemote] = []
        func attached() -> [AttachedWiiRemote] { remotes }
    }

    private struct StubFinder: PadFinder {
        let pads: [ConnectedPad]
        func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { pads }
    }

    private struct StubDisc: NintendoDiscReading {
        func disc(at url: URL) -> NintendoDisc? {
            NintendoDisc(platform: .wii, gameID: "RMCP01", title: nil, settingsName: "RMCP01r1")
        }
    }

    private final class SilentMonitor: PadPressMonitor {
        var onChange: ((PadState) -> Void)?
        func start() {}
        func stop() {}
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

    /// As SDL's driver lists one with a Nunchuk: Bluetooth bus, 057e:0306.
    private static let remote = ConnectedPad(
        guid: "050000007e0500000603000000006800", name: "Nintendo Wii Remote with Nunchuk",
        serial: "00-19-1d-aa-bb-cc", type: 1, playerIndex: -1, isGamepad: true,
        joystick: JoystickShape(axisCount: 6, buttonCount: 26, hatCount: 1, mapping: nil)
    )

    private static let userWiimotes = "[Wiimote1]\nDevice = SDL/3/PS4 Controller\nSource = 1\nButtons/A = `Button S`\n[Wiimote2]\nDevice = X\n"
    private let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/support"), cacheDirectory: URL(fileURLWithPath: "/cache"))
    private let gameFile = "/d/GameSettings/RMCP01r1.ini"
    private let real = RealController.wiiRemote.reference

    private func section(_ name: String, of text: String?) -> [String] {
        (INISectionEditor.body(ofSection: name, in: text ?? "") ?? []).filter { !$0.hasPrefix("#") && !$0.isEmpty }
    }

    // MARK: - Real remotes in Dolphin

    func testARealRemoteIsForOnePlayerAndOneLaunch() {
        let fs = FakeFS()
        fs.write("/d/Config/WiimoteNew.ini", Self.userWiimotes)
        let writer = DolphinPadConfigWriter(root: URL(fileURLWithPath: "/d"), fileSystem: fs, discReader: StubDisc())
        writer.installForLaunch(
            of: TestPads.game(emulator: BackendID.dolphin, console: "wii"),
            players: [TestPads.player(2, TestPads.dualSense, console: "wii")], realRemotes: [1]
        )
        XCTAssertEqual(section("Controls", of: fs.string(atPath: gameFile)), [
            "WiimoteProfile1 = OmniEmu Player 1", "WiimoteSource0 = 2", "PadType0 = 0",
            "WiimoteProfile2 = OmniEmu Player 2", "WiimoteSource1 = 1", "PadType1 = 0",
        ])
        // Dolphin applies a profile's own source after the game's.
        let profile = fs.string(atPath: "/d/Config/Profiles/Wiimote/OmniEmu Player 1.ini")
        XCTAssertEqual(section("Profile", of: profile), ["Device = SDL/3/PS4 Controller", "Buttons/A = `Button S`"])
        XCTAssertEqual(section("Wiimote2", of: profile), ["Device = X"])

        writer.removeInstalled()
        XCTAssertFalse(fs.fileExists(atPath: gameFile))
        XCTAssertFalse(fs.fileExists(atPath: "/d/Config/Profiles/Wiimote/OmniEmu Player 1.ini"))
        XCTAssertEqual(fs.string(atPath: "/d/Config/WiimoteNew.ini"), Self.userWiimotes)
    }

    func testRealRemoteLinesAreFoundAfterDolphinRewroteTheFile() {
        let rewritten = "[Controls]\nWiimoteProfile1 = OmniEmu Player 1\nWiimoteSource0 = 2\nPadType0 = 0\n[Core]\nCPUThread = False\n"
        XCTAssertEqual(DolphinPadConfigWriter.removingControls(from: rewritten), "[Core]\nCPUThread = False\n")
    }

    func testAPadsProfileDoesNotCarryTheUsersSource() throws {
        let users = Self.userWiimotes.replacingOccurrences(of: "Source = 1", with: "Source = 2")
        let text = DolphinPadConfigWriter.profile(
            for: TestPads.player(1, TestPads.dualShock4, console: "wii"),
            controller: try XCTUnwrap(DolphinController.all["wii"]), userSettings: users
        )
        XCTAssertFalse(section("Profile", of: text).contains { $0.hasPrefix("Source") })
    }

    private func launch(
        isGunGame: Bool, choosing pad: PadReference?, remotes: Int
    ) -> [String] {
        let fs = FakeFS(), store = PadLayoutStore(paths: paths, fs: FakeFS()), process = HeldProcess()
        store.setPad(pad, forPlayer: 1, playing: "wii")
        let provider = DolphinProvider(
            config: EmulatorConfig(id: BackendID.dolphin, displayName: "Dolphin", executable: "/D", extraArgs: ["-u", "/d"]),
            padConfig: DolphinPadConfigWriter(
                root: URL(fileURLWithPath: "/d"), fileSystem: fs, discReader: StubDisc()
            ),
            mediaScanner: MediaScannerImpl(fs: fs), discReader: StubDisc(),
            padLayouts: PadLaunchLayoutsImpl(store: store, finder: StubFinder(pads: [TestPads.dualSense])),
            wiiRemotes: StubRemotes(remotes: Array(repeating: .init(isBluetooth: true), count: remotes)),
            processLauncher: process,
            inheritedEnvironment: [:]
        )
        let game = TestPads.game(emulator: BackendID.dolphin, console: "wii", isLightGun: isGunGame)
        provider.launcher.launch(game, lightGuns: true)
        let lines = section("Controls", of: fs.string(atPath: gameFile))
        process.end?()
        XCTAssertFalse(fs.fileExists(atPath: gameFile))
        return lines
    }

    func testTheRemoteNeedNotBeOnYet() {
        XCTAssertTrue(launch(isGunGame: false, choosing: real, remotes: 0).contains("WiimoteSource0 = 2"))
    }

    func testInAGunGameOnlyAConnectedRemoteReplacesTheGun() {
        XCTAssertTrue(launch(isGunGame: true, choosing: real, remotes: 1).contains("WiimoteSource0 = 2"))
        XCTAssertEqual(launch(isGunGame: true, choosing: real, remotes: 0), [])
        XCTAssertEqual(launch(isGunGame: true, choosing: TestPads.dualSense.reference, remotes: 1), [])
        XCTAssertEqual(launch(isGunGame: true, choosing: nil, remotes: 1), [])
    }

    func testTheChoiceKeepsThePlayersPadForOtherControllers() {
        let store = PadLayoutStore(paths: paths, fs: FakeFS())
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        store.setPad(real, forPlayer: 1, playing: "wii")
        store.setPad(real, forPlayer: 2, playing: "wii")
        let layouts = PadLaunchLayoutsImpl(store: store, finder: StubFinder(pads: [TestPads.dualSense]))
        let wii = TestPads.game(emulator: BackendID.dolphin, console: "wii")
        XCTAssertEqual(layouts.realControllerPlayers(for: wii, emulator: .dolphin), [1, 2])
        XCTAssertEqual(layouts.players(for: wii, emulator: .dolphin, executable: "").map(\.player), [])
        let gameCube = TestPads.game(emulator: BackendID.dolphin, console: "gamecube")
        XCTAssertEqual(layouts.realControllerPlayers(for: gameCube, emulator: .dolphin), [])
        XCTAssertEqual(layouts.players(for: gameCube, emulator: .dolphin, executable: "").map(\.player), [1])
    }

    // MARK: - Pane

    private func makePane(store: PadLayoutStore) throws -> ControlsPaneController {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WiiRemoteTests"))
        defaults.removePersistentDomain(forName: "WiiRemoteTests")
        let pane = ControlsPaneController(
            subjects: [.init(
                scope: .console(key: "wii"), title: "Wii", playerCount: 4, listPads: { [] },
                realControllers: PadEmulator.dolphin.realControllers, pairingHelp: PadEmulator.dolphin.pairingHelp
            )],
            store: store, services: .fake(monitor: SilentMonitor(), defaults: defaults)
        )
        _ = pane.view
        return pane
    }

    private func descendants(of view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants(of: $0) } }

    func testARealRemoteHasNothingToRebind() throws {
        let store = PadLayoutStore(paths: paths, fs: FakeFS())
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        let pane = try makePane(store: store)
        XCTAssertNotNil(pane.editor)
        pane.choose(real)
        XCTAssertNil(pane.editor)
        XCTAssertNil(pane.selectedInput)
        let views = descendants(of: pane.view)
        XCTAssertTrue(try XCTUnwrap(views.first { $0 is ControlsListView }).isHiddenOrHasHiddenAncestor)
        let note = try XCTUnwrap(views.compactMap { $0 as? NSTextField }.first { $0.stringValue == RealController.wiiRemote.note })
        XCTAssertFalse(note.isHidden)
        let popups = views.compactMap { $0 as? NSPopUpButton }
        XCTAssertTrue(popups.contains { $0.titleOfSelectedItem == "Real Wii Remote" })
        XCTAssertTrue(popups.contains { $0.itemTitles.contains("Add a Wiimote…") })

        pane.chooseController(ConsoleControllerCatalog.gameCubeOnWiiKey)
        XCTAssertNotNil(pane.editor, "the pad is still there for the GameCube controller")
        XCTAssertTrue(note.isHidden)
    }

    // MARK: - Remotes as ordinary controllers

    func testOnlyBluetoothRemotesTurnSDLsDriverOn() {
        func hint(_ remotes: [Bool], base: [String: String] = [:]) -> String? {
            SDLWiiRemote.environment(base: base, finder: StubRemotes(remotes: remotes.map(AttachedWiiRemote.init)))[SDLWiiRemote.hint]
        }
        XCTAssertNil(hint([]))
        XCTAssertEqual(hint([true, true]), "1")
        XCTAssertNil(hint([true, false]), "a DolphinBar")
        XCTAssertEqual(hint([true], base: [SDLWiiRemote.hint: "0"]), "0")
    }

    func testSDLEmulatorsTakeARemoteAndDolphinReadsItItself() {
        for emulator in PadEmulator.all {
            let takes = [BackendID.mame, BackendID.duckStation, BackendID.pcsx2, BackendID.rpcs3].contains(emulator.id)
            for key in emulator.consoleKeys {
                XCTAssertEqual(emulator.takes(Self.remote.reference, asController: key), takes, key)
            }
            XCTAssertFalse(emulator.takes(real, asController: "wii"))
        }
    }

    func testPressesHaveTheRemotesNames() {
        var tracker = JoystickPressTracker()
        func reading(_ buttons: Set<Int>, hat: Int = 0, z: Int = -32768, stickY: Int = 0) -> JoystickReading {
            let axes = [0, stickY, 0, 0].map { JoystickReading.Axis(rest: 0, value: $0) }
                + [z, -32768].map { JoystickReading.Axis(rest: -32768, value: $0) }
            return JoystickReading(
                vendorID: 0x057e, productID: 0x0306, axes: axes, buttons: (0..<26).map(buttons.contains), hats: [hat]
            )
        }
        func names(_ reading: JoystickReading) -> Set<String> {
            let state = PadState(joysticks: tracker.update(with: [reading]))
            return Set(state.pressed(on: Self.remote.reference.kind).map(Self.remote.reference.kind.label))
        }
        XCTAssertEqual(names(reading([1])), ["A"])
        XCTAssertEqual(names(reading([2, 9])), ["1 / Y", "C / L"])
        XCTAssertEqual(names(reading([], hat: 1, z: 32767)), ["D-pad up", "Z / ZL"])
        XCTAssertEqual(names(reading([], stickY: -30000)), ["Stick up"])
        XCTAssertEqual(names(reading([5, 15])), [], "Home reaches no emulator")
    }

    func testEmulatorsGetGamepadControls() throws {
        let store = PadLayoutStore(paths: paths, fs: FakeFS())
        let reference = Self.remote.reference
        store.setPad(reference, forPlayer: 1, playing: "psx")
        var bindings = store.bindings(for: .console(key: "psx"), player: 1, kind: reference.kind)
        XCTAssertEqual(bindings["button_cross"], [.joystick(.button(0))])
        bindings["button_cross"] = [.joystick(.button(3))]
        bindings["trigger_left"] = [.joystick(.axis(4, .full))]
        store.setBindings(bindings, for: .console(key: "psx"), player: 1, kind: reference.kind)
        let layouts = PadLaunchLayoutsImpl(store: store, finder: StubFinder(pads: [TestPads.dualSense, Self.remote]))
        let player = try XCTUnwrap(layouts.players(
            for: TestPads.game(emulator: BackendID.duckStation, console: "psx"), emulator: .duckStation, executable: ""
        ).first)
        XCTAssertEqual(player.pad, Self.remote)
        XCTAssertEqual(player.inputs(for: "button_cross"), [.north])
        XCTAssertEqual(player.inputs(for: "trigger_left"), [.leftTrigger])
        XCTAssertEqual(player.inputs(for: "dpad_up"), [.dpadUp])
        XCTAssertEqual(player.inputs(for: "stick_left.up"), [.leftStickUp])
    }

    func testEveryGamepadControlSurvivesTheWayThroughSDLsNumbers() throws {
        let profile = try XCTUnwrap(SDLWiiRemote.profiles[JoystickModel(vendorID: 0x057e, productID: 0x0330)])
        for control in PadControl.allCases {
            let input = try XCTUnwrap(profile.controls[control])
            XCTAssertNotNil(profile.names[input])
            XCTAssertEqual(SDLWiiRemote.gamepadBindings(["x": [.joystick(input)]]), ["x": [.control(control)]])
        }
    }

    /// SDL's driver for remotes finds them at once, before the pads that
    /// come through Apple's framework.
    func testPCSX2GetsARemoteBeforeAGamepad() {
        let order = PCSX2PadOrder(players: [
            TestPads.player(1, TestPads.dualSense, index: 0, console: "ps2"),
            TestPads.player(2, Self.remote, index: 1, console: "ps2"),
        ])
        XCTAssertEqual(order.players.map(\.index), [1, 0])
        XCTAssertEqual(order.hints["SDL_JOYSTICK_HIDAPI_PS5"], "0")
    }
}
