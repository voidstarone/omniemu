import XCTest
@testable import OmniEmu

private enum Knob {
    static let spinner = ConsoleControllerCatalog.arcadeSpinnerKey
    static let trackball = ConsoleControllerCatalog.arcadeTrackballKey
    static let paddle = ConsoleControllerCatalog.atariPaddleKey
    static let driving = ConsoleControllerCatalog.atariDrivingKey
    static let all = [spinner, trackball, paddle, driving]
}

/// A player with the layout their device starts with.
private func player(_ number: Int, _ pad: ConnectedPad, _ controller: String, changes: PadBindings = [:]) -> PlayerPad {
    PlayerPad(
        player: number, controllerKey: controller, pad: pad, index: 0, nameOrdinal: 1,
        bindings: ConsoleInputCatalog.defaultBindings(forConsoleKey: controller, kind: pad.reference.kind)
            .merging(changes) { _, new in new }
    )
}

// MARK: - Mouse input

final class MouseInputTests: XCTestCase {
    private let left = MouseInput.motion(.x, .negative)

    func testSavedForm() throws {
        let inputs: [String: MouseInput] = [
            "mouseX-": left, "mouseX+": .motion(.x, .positive), "mouseY-": .motion(.y, .negative),
            "mouseY+": .motion(.y, .positive), "mouseButton1": .button(0), "mouseButton12": .button(11),
        ]
        for (text, input) in inputs {
            XCTAssertEqual(input.rawValue, text)
            XCTAssertEqual(PadInput(rawValue: text), .mouse(input))
        }
        for text in ["mouse", "mouseZ+", "mouseX", "mouseButton", "mouseButton0", "mouseButton-1", "mouseButton1x"] {
            XCTAssertNil(PadInput(rawValue: text), text)
        }
        // What older layouts hold still means the same.
        XCTAssertEqual(PadInput(rawValue: "leftStickLeft"), .control(.leftStickLeft))
        XCTAssertEqual(PadInput(rawValue: "axis0-"), .joystick(.axis(0, .negativeHalf)))
        XCTAssertEqual(PadInput(rawValue: "button5"), .joystick(.button(5)))
    }

    func testMovementIsOneAxisWithTwoWays() {
        XCTAssertEqual(PadInput.mouse(left).opposite, .mouse(.motion(.x, .positive)))
        XCTAssertNil(PadInput.mouse(.button(0)).opposite)
        let turn = TwoWayBinding(decrease: [.mouse(.motion(.x, .positive))], increase: [.mouse(left)])
        XCTAssertEqual(turn.axes.map(\.axis), [.mouse(.x)])
        XCTAssertEqual(turn.axes.map(\.isReversed), [true])
    }

    func testOnlyAClearPushCounts() {
        var tracker = MouseMotionTracker()
        XCTAssertNil(tracker.move(x: 10, y: 3))
        XCTAssertNil(tracker.move(x: -10, y: -3))
        XCTAssertNil(tracker.move(x: -39, y: 5))
        XCTAssertEqual(tracker.move(x: -5, y: 0), left)
        var slanted = MouseMotionTracker()
        XCTAssertNil(slanted.move(x: 50, y: 45), "neither way")
        XCTAssertEqual(slanted.move(x: 0, y: 60), .motion(.y, .positive))
    }

    func testEveryControllerHasALayoutForEveryDevice() {
        for key in Knob.all {
            let ids = Set(ConsoleInputCatalog.inputs(forConsoleKey: key).map(\.id))
            let pad = ConsoleInputCatalog.defaultBindings(forConsoleKey: key, kind: .gamepad(.dualSense))
            XCTAssertEqual(Set(pad.keys), ids, key)
            XCTAssertFalse(pad.values.contains([]), key)
            let mouse = ConsoleInputCatalog.defaultBindings(forConsoleKey: key, kind: .mouse)
            XCTAssertEqual(Set(mouse.keys), ids, key)
            for id in ids where !id.hasPrefix("stick.") && (id.contains(".") || id == "button_1" || id == "button_fire") {
                XCTAssertEqual(mouse[id]?.count, 1, "\(key) \(id)")
            }
        }
    }
}

// MARK: - Pads and layouts

@MainActor
final class MouseDeviceTests: XCTestCase {
    private let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/support"), cacheDirectory: URL(fileURLWithPath: "/cache"))

    private struct FakeFinder: PadFinder {
        var pads: [ConnectedPad]
        func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { pads }
    }

    func testListedLastAndOnlyWhereItCanPlay() {
        let finder = MousePadFinderImpl(pads: FakeFinder(pads: [TestPads.dualSense]))
        XCTAssertEqual(finder.pads(seenBy: .mame, executable: ""), [TestPads.dualSense, .mouse])
        XCTAssertEqual(finder.pads(seenBy: .pcsx2, executable: ""), [TestPads.dualSense])
        XCTAssertTrue(ConnectedPad.mouse.isPlayable)
        let mouse = PadReference.mouse
        XCTAssertEqual(ConnectedPad.mouse.reference, mouse)
        XCTAssertTrue(PadEmulator.mame.takes(mouse, asController: Knob.spinner))
        XCTAssertFalse(PadEmulator.mame.takes(mouse, asController: "arcade"))
        XCTAssertFalse(PadEmulator.mame.takes(mouse, asController: ConsoleControllerCatalog.arcadeWheelKey))
        XCTAssertTrue(PadEmulator.mame.takesLayouts(for: mouse))
        XCTAssertFalse(PadEmulator.all.contains { $0.id != BackendID.mame && $0.takesLayouts(for: mouse) })
        let atari = PadEmulator.emulator(id: BackendID.retroArch, consoleKey: "a2600")
        XCTAssertEqual(atari?.takes(mouse, asController: Knob.paddle), true)
        XCTAssertEqual(atari?.takes(mouse, asController: "a2600"), false)
    }

    func testBelongsToOnePlayerAndOneController() throws {
        let fs = FakeFS(), store = PadLayoutStore(paths: paths, fs: fs)
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        store.setPad(.mouse, forPlayer: 1, playing: Knob.spinner)
        store.setPad(.mouse, forPlayer: 2, playing: Knob.spinner)
        let loaded = PadLayoutStore(paths: paths, fs: fs)
        XCTAssertEqual(loaded.pad(forPlayer: 1, playing: Knob.spinner), TestPads.dualSense.reference)
        XCTAssertEqual(loaded.pad(forPlayer: 2, playing: Knob.spinner)?.kind, .mouse)
        XCTAssertNil(loaded.pad(forPlayer: 2, playing: "arcade"))
        XCTAssertEqual(loaded.bindings(for: .console(key: Knob.spinner), player: 2, kind: .mouse)["spinner.left"], [.mouse(.motion(.x, .negative))])
    }

    func testLightGunGamesUseTheGamepad() {
        let store = PadLayoutStore(paths: paths, fs: FakeFS())
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        store.setControllerKey(Knob.trackball, for: .console(key: "arcade"), player: 1)
        store.setPad(.mouse, forPlayer: 1, playing: Knob.trackball)
        let layouts = PadLaunchLayoutsImpl(store: store, finder: FakeFinder(pads: [TestPads.dualSense, .mouse]))
        func pads(isLightGun: Bool) -> [ConnectedPad] {
            layouts.players(
                for: TestPads.game(emulator: BackendID.mame, console: "arcade", isLightGun: isLightGun),
                emulator: .mame, executable: "/m"
            ).map(\.pad)
        }
        XCTAssertEqual(pads(isLightGun: false), [.mouse])
        XCTAssertEqual(pads(isLightGun: true), [TestPads.dualSense])
    }

    // MARK: The pane

    private final class FakeMonitor: PadPressMonitor {
        var onChange: ((PadState) -> Void)?
        func start() {}
        func stop() {}
    }

    private final class FakeCapture: MouseCapture {
        var onEnd: ((MouseInput?) -> Void)?
        func start(in window: NSWindow?) {}
        func listen(in window: NSWindow?) {}
        func stop() {}
    }

    private func makePane(_ console: String, store: PadLayoutStore, capture: MouseCapture, takesLayouts: Bool = true) throws -> ControlsPaneController {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PaddleTests"))
        defaults.removePersistentDomain(forName: "PaddleTests")
        let pane = ControlsPaneController(
            subjects: [.init(
                scope: .console(key: console), title: "T", playerCount: 2, listPads: { [] }, takes: { _, _ in true },
                takesLayouts: { _ in takesLayouts }
            )],
            store: store, services: .fake(monitor: FakeMonitor(), mouse: capture, defaults: defaults)
        )
        _ = pane.view
        return pane
    }

    func testOnePushSetsBothWaysAndMovesOn() throws {
        let store = PadLayoutStore(paths: paths, fs: FakeFS()), capture = FakeCapture()
        let pane = try makePane("arcade", store: store, capture: capture)
        pane.show(connected: [.mouse])
        pane.chooseController(Knob.spinner)
        pane.choose(.mouse)
        pane.continueCheckbox.performClick(nil)
        pane.select(try XCTUnwrap(pane.editor?.inputs.first { $0.id == "spinner.left" }))
        capture.onEnd?(nil)
        XCTAssertEqual(pane.selectedInput?.id, "spinner.left", "Esc changes nothing")
        capture.onEnd?(.motion(.y, .positive))
        let scope = PadLayoutScope.console(key: Knob.spinner)
        XCTAssertEqual(store.bindings(for: scope, player: 1, kind: .mouse)["spinner.left"], [.mouse(.motion(.y, .positive))])
        XCTAssertEqual(store.bindings(for: scope, player: 1, kind: .mouse)["spinner.right"], [.mouse(.motion(.y, .negative))])
        XCTAssertNotEqual(pane.selectedInput?.id, "spinner.left")
        pane.select(try XCTUnwrap(pane.editor?.inputs.first { $0.id == "button_1" }))
        capture.onEnd?(.button(1))
        XCTAssertEqual(store.bindings(for: scope, player: 1, kind: .mouse)["button_1"], [.mouse(.button(1))])
        XCTAssertEqual(store.bindings(for: scope, player: 1, kind: .mouse)["button_2"], [])
    }

    func testFixedMouseCannotBeChanged() throws {
        let store = PadLayoutStore(paths: paths, fs: FakeFS()), capture = FakeCapture()
        let pane = try makePane("a2600", store: store, capture: capture, takesLayouts: false)
        pane.show(connected: [.mouse])
        pane.chooseController(Knob.paddle)
        pane.choose(.mouse)
        pane.select(try XCTUnwrap(pane.editor?.inputs.first { $0.id == "button_paddle" }))
        capture.onEnd?(.button(1))
        XCTAssertEqual(
            store.bindings(for: .console(key: Knob.paddle), player: 1, kind: .mouse)["button_paddle"], [.mouse(.button(0))]
        )
    }
}

// MARK: - MAME

@MainActor
final class MAMEKnobTests: XCTestCase {
    private func text(_ players: [PlayerPad]) -> String {
        MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(), games: [:], globalPorts: MAMEPortOverrides(),
            pads: MAMEPadPorts(players: players)
        )
    }

    private func row(_ type: String, _ sequence: String = "standard", of text: String) -> String? {
        text.components(separatedBy: "<port type=\"\(type)\">").dropFirst().first?
            .components(separatedBy: "</port>")[0]
            .components(separatedBy: "<newseq type=\"\(sequence)\">").dropFirst().first?
            .components(separatedBy: "</newseq>").first?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testGamepadTurnsAndRolls() {
        let spinner = text([player(1, TestPads.dualSense, Knob.spinner)])
        for port in ["DIAL", "PADDLE", "POSITIONAL"] {
            XCTAssertEqual(row("P1_\(port)", of: spinner), "JOYCODE_1_XAXIS OR MOUSECODE_1_XAXIS")
            XCTAssertEqual(row("P1_\(port)_V", of: spinner), "JOYCODE_1_XAXIS OR MOUSECODE_1_YAXIS")
        }
        XCTAssertTrue(row("P1_JOYSTICK_LEFT", of: spinner)?.hasPrefix("JOYCODE_1_HAT1LEFT") == true)
        XCTAssertNil(row("P1_TRACKBALL_X", of: spinner))

        let ball = text([player(2, TestPads.dualSense, Knob.trackball, changes: [
            "trackball.up": [.dpadUp], "trackball.down": [.dpadDown],
        ])])
        XCTAssertEqual(row("P2_TRACKBALL_X", of: ball), "JOYCODE_2_XAXIS OR MOUSECODE_2_XAXIS")
        XCTAssertEqual(row("P2_TRACKBALL_Y", "decrement", of: ball), "JOYCODE_2_HAT1UP OR KEYCODE_R")
        XCTAssertEqual(row("P2_MOUSE_Y", "increment", of: ball), "JOYCODE_2_HAT1DOWN OR KEYCODE_F")
        XCTAssertEqual(MAMEPadPorts(players: [player(1, TestPads.dualSense, Knob.spinner)]).launchArguments, [])
    }

    func testTheMouseIsRelativeAndItsPlayersAlone() {
        let players = [
            player(1, TestPads.dualSense, Knob.trackball),
            player(2, .mouse, Knob.trackball, changes: [
                "trackball.up": [.mouse(.motion(.y, .positive))], "trackball.down": [.mouse(.motion(.y, .negative))],
            ]),
        ]
        let text = text(players)
        XCTAssertEqual(row("P2_TRACKBALL_X", of: text), "MOUSECODE_1_XAXIS")
        XCTAssertEqual(row("P2_TRACKBALL_Y", of: text), "MOUSECODE_1_YAXIS_REVERSE")
        XCTAssertEqual(row("P1_TRACKBALL_X", of: text), "JOYCODE_1_XAXIS", "the mouse is taken")
        XCTAssertTrue(row("P2_BUTTON2", of: text)?.hasPrefix("MOUSECODE_1_BUTTON2") == true)
        XCTAssertNotNil(try? XMLDocument(xmlString: text))
        let ports = MAMEPadPorts(players: players)
        XCTAssertEqual(ports.pins.dropFirst(MAMEGunJoysticks.pins.count).map(\.device), [TestPads.dualSense.guid], "nothing to pin")
        XCTAssertEqual(ports.launchArguments, ["-mouse"])
        XCTAssertFalse(ports.portTypes.contains("P2_BUTTON6"), "stays MAME's own")
        XCTAssertTrue(ports.portTypes.contains("P1_BUTTON6"))
    }

    private final class RecordingProcess: ProcessLaunching {
        let isRunning = false
        let launchedPID: Int32? = nil
        private(set) var arguments: [String] = []

        func launch(
            executable: URL, arguments: [String], workingDirectory: URL?, environment: [String: String]?, label: String,
            onTermination: @escaping @MainActor () -> Void, onFailure: @escaping @MainActor (Error) -> Void
        ) -> Bool {
            self.arguments = arguments
            return true
        }
        func terminate() {}
    }

    func testGunsKeepTheMouseOff() {
        for lightGuns in [false, true] {
            let process = RecordingProcess()
            let launcher = MAMELauncher(
                executable: "/m", extraArgs: ["-window"], padArguments: { ["-mouse"] }, wiiRemotes: NoWiiRemotes(),
                processLauncher: process, inheritedEnvironment: [:], fileSystem: FakeFS()
            )
            _ = launcher.launch(TestPads.game(emulator: BackendID.mame, console: "arcade"), lightGuns: lightGuns)
            XCTAssertTrue(process.arguments.contains("-window"))
            XCTAssertEqual(process.arguments.contains("-mouse"), !lightGuns)
        }
    }

    func testNoMouseNoOption() {
        XCTAssertEqual(MAMEPadPorts.none.launchArguments, [])
        XCTAssertEqual(MAMEPadCode.code(for: .mouse(.motion(.y, .negative)), joystick: 3), "MOUSECODE_1_YAXIS_UP_SWITCH")
        XCTAssertNil(MAMEPadCode.pedalCode(for: .mouse(.motion(.x, .positive)), joystick: 1))
    }
}

// MARK: - Atari 2600

@MainActor
final class AtariPaddleTests: XCTestCase {
    private struct NoPads: SystemPads { var connected: [SystemPad] = [] }

    private func launch(_ players: [PlayerPad], core: String, fs: FakeFS = FakeFS()) throws -> (launch: RetroArchConfigText, remap: RetroArchConfigText)? {
        fs.write("/ra/retroarch.cfg", "input_remapping_directory = \"/ra/remaps\"\nrgui_config_directory = \"/ra\"\n")
        let config = RetroArchPadConfig(
            settingsFile: URL(fileURLWithPath: "/ra/retroarch.cfg"), launchDirectory: URL(fileURLWithPath: "/m"),
            fileSystem: fs, systemPads: NoPads()
        )
        let game = GameDefinition(
            shortName: "g", title: "G", year: nil, publisher: nil, systemKey: "retroarch:a2600", systemTitle: "a2600",
            emulatorID: BackendID.retroArch, mediaURL: URL(fileURLWithPath: "/roms/set/Game.bin"),
            consoleKey: "a2600", launchHints: ["core": "/cores/\(core)_libretro.dylib"]
        )
        guard config.installForLaunch(of: game, players: players, arguments: []) != [] else { return nil }
        let name = core == "stella" ? "Stella" : "Stella 2014"
        return (
            RetroArchConfigText(try XCTUnwrap(fs.string(atPath: "/m/launch.cfg"))),
            RetroArchConfigText(try XCTUnwrap(fs.string(atPath: "/m/remaps/\(name)/\(name).rmp")))
        )
    }

    private func devices(_ first: String, _ second: String?) throws -> [String?] {
        var players = [player(1, TestPads.dualSense, first)]
        if let second { players.append(player(2, TestPads.dualShock4, second)) }
        let remap = try XCTUnwrap(launch(players, core: "stella")).remap
        return [remap["input_libretro_device_p1"], remap["input_libretro_device_p2"]]
    }

    func testAPairOfPaddlesSharesTheFirstPort() throws {
        XCTAssertEqual(try devices(Knob.paddle, nil), ["1281", nil])
        XCTAssertEqual(try devices(Knob.paddle, Knob.paddle), ["1281", "1"])
        XCTAssertEqual(try devices("a2600", Knob.paddle)[1], "1281", "the first port has a joystick")
        XCTAssertEqual(try devices(Knob.driving, Knob.driving), ["1537", "1537"])
    }

    func testBothCoresTakeAStick() throws {
        let pads = [player(1, TestPads.dualSense, Knob.paddle), player(2, TestPads.dualShock4, Knob.driving)]
        let stella = try XCTUnwrap(launch(pads, core: "stella")).remap
        XCTAssertEqual(stella["input_player1_btn_b"], "0")
        XCTAssertEqual(stella["input_player1_btn_y"], "-1")
        let old = try XCTUnwrap(launch(pads, core: "stella2014")).remap
        XCTAssertEqual(old["input_player1_btn_b"], "1", "paddles fire with Y")
        XCTAssertEqual(old["input_player2_stk_l_x-"], "6", "the driving controller is a d-pad")
        XCTAssertEqual(old["input_libretro_device_p1"], "1")
    }

    func testMouseGoesStraightToStella() throws {
        let mouse = player(1, .mouse, Knob.paddle)
        let files = try XCTUnwrap(launch([mouse], core: "stella"))
        XCTAssertEqual(files.launch["input_auto_mouse_grab"], "true")
        XCTAssertNil(files.launch["input_player1_device_reservation_type"])
        XCTAssertNil(files.remap["input_player1_btn_b"])
        XCTAssertEqual(files.remap["input_libretro_device_p1"], "1281")
        XCTAssertNil(try launch([mouse], core: "stella2014"), "left to the user's own setup")
        let pad = try XCTUnwrap(launch([player(1, TestPads.dualSense, Knob.paddle)], core: "stella"))
        XCTAssertNil(pad.launch["input_auto_mouse_grab"])
    }
}
