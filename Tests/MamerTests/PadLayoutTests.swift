import XCTest
@testable import mamer

/// The pads tests play with. GUIDs are real ones; serials are invented.
enum TestPads {
    static let dualSense = ConnectedPad(
        guid: "050057564c050000e60c000000016800", name: "DualSense Wireless Controller",
        serial: "aa-bb-01", type: 6, playerIndex: 0, isGamepad: true
    )
    static let dualShock4 = ConnectedPad(
        guid: "05008fe54c050000c405000000016800", name: "PS4 Controller",
        serial: "CC:DD:02", type: 5, playerIndex: 1, isGamepad: true
    )

    static func player(
        _ player: Int, _ pad: ConnectedPad, index: Int = 0, console: String, changes: PadBindings = [:]
    ) -> PlayerPad {
        PlayerPad(
            player: player, controllerKey: console, pad: pad, index: index, nameOrdinal: 1,
            bindings: ConsoleInputCatalog.defaultBindings(forConsoleKey: console).merging(changes) { _, new in new }
        )
    }

    static func game(emulator: String, console: String, serial: String? = nil, isLightGun: Bool = false) -> GameDefinition {
        GameDefinition(
            shortName: "g", title: "G", year: nil, publisher: nil, systemKey: "\(emulator):\(console)",
            systemTitle: console, emulatorID: emulator, mediaURL: URL(fileURLWithPath: "/g.iso"),
            serial: serial, consoleKey: console, isLightGun: isLightGun
        )
    }
}

@MainActor
final class PadLayoutTests: XCTestCase {
    private let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/support"), cacheDirectory: URL(fileURLWithPath: "/cache"))
    private let console = PadLayoutScope.console(key: "ps2")
    private let game = PadLayoutScope.game(id: "pcsx2:g", consoleKey: "ps2")

    // MARK: - Catalog

    /// A control in the layouts must exist on the console, and the other
    /// way round every input needs a name in its emulator.
    func testEveryRebindableInputHasADefaultAndAnEmulatorName() {
        let names: [String: Set<String>] = [
            "psx": Set(SDLPadSection.dualShockInputNames.keys),
            "ps2": Set(PCSX2PadConfigWriter.section.inputNames.keys),
            "ps3": Set(RPCS3PadProfiles.inputNames.keys),
        ]
        for key in PadEmulator.all.flatMap(\.consoleKeys) {
            let inputs = ConsoleInputCatalog.inputs(forConsoleKey: key)
            XCTAssertFalse(inputs.isEmpty, key)
            XCTAssertEqual(inputs.count, Set(inputs.map(\.id)).count, key)
            for (input, controls) in ConsoleInputCatalog.defaultBindings(forConsoleKey: key) {
                XCTAssertFalse(controls.isEmpty, "\(key) \(input)")
            }
            if let names = names[key] { XCTAssertEqual(Set(inputs.map(\.id)), names, key) }
        }
        XCTAssertEqual(Set(RPCS3PadProfiles.controlNames.keys), Set(PadControl.allCases))
    }

    // MARK: - Store

    func testGameKeepsOnlyItsDifferencesFromTheSystem() {
        let fs = FakeFS()
        let store = PadLayoutStore(paths: paths, fs: fs)
        var bindings = store.bindings(for: game, player: 1, family: .dualSense)
        bindings["button_cross"] = [.north]
        store.setBindings(bindings, for: game, player: 1, family: .dualSense)

        var system = store.bindings(for: console, player: 1, family: .dualSense)
        system["button_circle"] = [.leftTrigger]
        store.setBindings(system, for: console, player: 1, family: .dualSense)

        let reloaded = PadLayoutStore(paths: paths, fs: fs)
        let result = reloaded.bindings(for: game, player: 1, family: .dualSense)
        XCTAssertEqual(result["button_cross"], [.north])
        XCTAssertEqual(result["button_circle"], [.leftTrigger], "a later system change reaches the game")
        XCTAssertEqual(reloaded.bindings(for: console, player: 1, family: .dualSense)["button_cross"], [.south])
        // Other players and other kinds of pad are their own.
        XCTAssertEqual(reloaded.bindings(for: game, player: 2, family: .dualSense)["button_cross"], [.south])
        XCTAssertEqual(reloaded.bindings(for: game, player: 1, family: .dualShock4)["button_cross"], [.south])
        XCTAssertTrue(reloaded.hasChanges(for: game))
        reloaded.setBindings(reloaded.inherited(by: game, player: 1, family: .dualSense), for: game, player: 1, family: .dualSense)
        XCTAssertFalse(reloaded.hasChanges(for: game))
    }

    /// The PlayStation came with two controllers; each has its own layout,
    /// chosen per player for the system and, where it differs, per game.
    func testPlayStationControllerIsChosenPerSystemAndGame() {
        let fs = FakeFS()
        let store = PadLayoutStore(paths: paths, fs: fs)
        let system = PadLayoutScope.console(key: "psx"), game = PadLayoutScope.game(id: "duckstation:g", consoleKey: "psx")
        let digital = ConsoleControllerCatalog.digitalPlayStationKey
        XCTAssertEqual(store.controllerKey(for: game, player: 1), "psx", "the DualShock is the usual one")
        XCTAssertNotNil(store.bindings(for: game.playedWith("psx"), player: 1, family: .dualSense)["stick_left.up"])
        XCTAssertNil(store.bindings(for: game.playedWith(digital), player: 1, family: .dualSense)["stick_left.up"])

        store.setControllerKey(digital, for: system, player: 1)
        XCTAssertEqual(store.controllerKey(for: game, player: 1), digital)
        XCTAssertEqual(store.controllerKey(for: game, player: 2), "psx")
        XCTAssertFalse(store.hasChanges(for: game))
        store.setControllerKey("psx", for: game, player: 1)

        var bindings = store.bindings(for: game.playedWith(digital), player: 1, family: .dualSense)
        bindings["dpad_up"] = [.dpadUp, .leftStickUp]
        store.setBindings(bindings, for: game.playedWith(digital), player: 1, family: .dualSense)

        let reloaded = PadLayoutStore(paths: paths, fs: fs)
        XCTAssertEqual(reloaded.controllerKey(for: system, player: 1), digital)
        XCTAssertEqual(reloaded.controllerKey(for: game, player: 1), "psx")
        XCTAssertEqual(reloaded.bindings(for: game, player: 1, family: .dualSense)["dpad_up"], [.dpadUp])
        XCTAssertEqual(
            reloaded.bindings(for: game.playedWith(digital), player: 1, family: .dualSense)["dpad_up"], [.dpadUp, .leftStickUp]
        )
        reloaded.setControllerKey(digital, for: game, player: 1)
        XCTAssertTrue(reloaded.hasChanges(for: game), "the game's digital layout is still its own")
    }

    /// Files saved before there was a choice of controller still load.
    func testLayoutsWithoutControllerChoicesLoad() {
        let fs = FakeFS()
        fs.write("/support/pad-layouts.json", """
        {"pads":{},"games":{},"consoles":{"psx":{"1":{"dualSense":{"button_cross":["north"]}}}}}
        """)
        let store = PadLayoutStore(paths: paths, fs: fs)
        XCTAssertEqual(store.bindings(for: .console(key: "psx"), player: 1, family: .dualSense)["button_cross"], [.north])
    }

    func testAPadBelongsToOnePlayer() {
        let store = PadLayoutStore(paths: paths, fs: FakeFS())
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        store.setPad(TestPads.dualSense.reference, forPlayer: 2)
        XCTAssertNil(store.pad(forPlayer: 1))
        XCTAssertEqual(store.pad(forPlayer: 2)?.family, .dualSense)
    }

    // MARK: - Editor

    func testBindingSwapsWithTheInputThatLosesItsButton() throws {
        let inputs = ConsoleInputCatalog.inputs(forConsoleKey: "ps2")
        let defaults = ConsoleInputCatalog.defaultBindings(forConsoleKey: "ps2")
        var editor = PadLayoutEditor(inputs: inputs, inherited: defaults, bindings: defaults)
        let cross = try XCTUnwrap(inputs.first { $0.id == "button_cross" })
        let circle = try XCTUnwrap(inputs.first { $0.id == "button_circle" })
        editor.bind(.east, to: cross)
        XCTAssertEqual(editor.controls(for: cross), [.east])
        XCTAssertEqual(editor.controls(for: circle), [.south])
        XCTAssertTrue(editor.isChanged(cross))
        editor.bind(.leftShoulder, to: cross, adding: true)
        XCTAssertEqual(editor.controls(for: cross), [.east, .leftShoulder])
        editor.clear(cross)
        XCTAssertEqual(editor.controls(for: cross), [])
        editor.restore()
        XCTAssertEqual(editor.bindings, defaults)
    }

    // MARK: - Pads

    func testPadIdentityComesFromTheGUIDAndSerial() {
        XCTAssertEqual(TestPads.dualShock4.vendorID, 0x054C)
        XCTAssertEqual(TestPads.dualShock4.productID, 0x05C4)
        XCTAssertEqual(TestPads.dualShock4.reference.serial, "ccdd02")
        XCTAssertEqual(TestPads.dualShock4.reference.family, .dualShock4)
    }

    private struct FakeFinder: PadFinder {
        var pads: [ConnectedPad]
        func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { pads }
    }

    func testPlayersKeepTheirPadsWhateverOrderTheEmulatorListsThem() {
        let store = PadLayoutStore(paths: paths, fs: FakeFS())
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        store.setPad(TestPads.dualShock4.reference, forPlayer: 2)
        var first = TestPads.dualShock4, second = TestPads.dualSense
        first.playerIndex = 0
        second.playerIndex = 1
        let layouts = PadLaunchLayoutsImpl(store: store, finder: FakeFinder(pads: [first, second]))
        let ps2 = TestPads.game(emulator: BackendID.pcsx2, console: "ps2")
        let players = layouts.players(for: ps2, emulator: .pcsx2, executable: "/pcsx2")
        XCTAssertEqual(players.map(\.player), [1, 2])
        XCTAssertEqual(players.map(\.index), [1, 0])
        XCTAssertEqual(players.map(\.pad.type), [6, 5])
        // A player whose pad is away is left to the emulator.
        let alone = PadLaunchLayoutsImpl(store: store, finder: FakeFinder(pads: [TestPads.dualShock4]))
        XCTAssertEqual(alone.players(for: ps2, emulator: .pcsx2, executable: "/pcsx2").map(\.player), [2])
    }

    func testEmulatorsNumberPadsWithoutASuggestion() {
        var pads = [TestPads.dualSense, TestPads.dualShock4, TestPads.dualSense]
        pads[0].playerIndex = 1
        pads[2].playerIndex = -1
        XCTAssertEqual(pads.assignedPlayerIndexes, [1, 0, 2])
    }

    func testFinderFallsBackToTheIntelHelper() throws {
        final class Runner: ProcessRunner, @unchecked Sendable {
            var requests: [ProcessRequest] = []
            func run(_ request: ProcessRequest) throws -> ProcessResult {
                requests.append(request)
                guard request.arguments.contains("-x86_64") else { return ProcessResult(terminationStatus: 1) }
                return ProcessResult(terminationStatus: 0, output: try JSONEncoder().encode([TestPads.dualSense]))
            }
        }
        let fs = FakeFS()
        fs.addFile("/helper")
        fs.addFile("/P.app/Contents/Frameworks/libSDL3.0.dylib")
        let runner = Runner()
        let finder = PadFinderImpl(runner: runner, fs: fs, helper: URL(fileURLWithPath: "/helper"))
        XCTAssertEqual(finder.pads(seenBy: .pcsx2, executable: "/P.app/Contents/MacOS/P"), [TestPads.dualSense])
        XCTAssertEqual(runner.requests.count, 2)
        // The guns' mappings must be there, or gun numbers would differ.
        XCTAssertTrue(runner.requests[1].arguments.contains { $0.hasPrefix("SDL_GAMECONTROLLERCONFIG=") })
    }
}

/// What each emulator is told about the players' pads.
@MainActor
final class PadConfigWriterTests: XCTestCase {
    private func value(_ key: String, inSection section: String, of text: String) -> [String] {
        (INISectionEditor.body(ofSection: section, in: text) ?? [])
            .filter { $0.hasPrefix("\(key) = ") }.map { String($0.dropFirst(key.count + 3)) }
    }

    // MARK: - DuckStation

    func testDuckStationNamesPadsAsItDoesItself() {
        XCTAssertEqual(DuckStationPadConfig.deviceName(TestPads.dualSense), "SDL-050057564c050000e60c000000016800-aa-bb-01")
        // Colons are not plain, so the serial is written in hex.
        XCTAssertEqual(
            DuckStationPadConfig.deviceName(TestPads.dualShock4),
            "SDL-SB-05008fe54c050000c405000000016800-43433a44443a3032"
        )
    }

    func testDuckStationGameFileHoldsBothPlayersAndGoesAwayAgain() throws {
        let fs = FakeFS()
        fs.write("/ds/settings.ini", """
        [ControllerPorts]
        MultitapMode = Disabled

        [Pad1]
        Type = AnalogController
        AnalogDeadzone = 0.2
        Analog = Keyboard/BracketLeft
        Cross = SDL-old-pad/A
        Cross = Keyboard/X
        LargeMotor = SDL-old-pad/LargeMotor

        [Pad2]
        Type = None
        """)
        var players = [
            TestPads.player(1, TestPads.dualShock4, console: "psx", changes: ["button_cross": [.north, .leftStickUp]]),
            TestPads.player(2, TestPads.dualSense, console: "psx"),
        ]
        let writer = DuckStationGunConfigWriter(
            settingsDirectory: URL(fileURLWithPath: "/ds/gamesettings"), fileSystem: fs, pads: { _ in players }
        )
        let game = TestPads.game(emulator: BackendID.duckStation, console: "psx", serial: "SLUS-00001")
        let file = "/ds/gamesettings/SLUS-00001.ini"
        writer.prepareForLaunch(of: game, lightGuns: false)
        let text = try XCTUnwrap(fs.string(atPath: file))
        let ps4 = DuckStationPadConfig.deviceName(TestPads.dualShock4)
        XCTAssertEqual(value("UseGameSettingsForController", inSection: "ControllerPorts", of: text), ["true"])
        XCTAssertEqual(value("MultitapMode", inSection: "ControllerPorts", of: text), ["Disabled"])
        XCTAssertEqual(value("Cross", inSection: "Pad1", of: text), ["Keyboard/X", "\(ps4)/Y", "\(ps4)/-LeftY"])
        XCTAssertEqual(value("AnalogDeadzone", inSection: "Pad1", of: text), ["0.2"])
        XCTAssertEqual(value("LargeMotor", inSection: "Pad1", of: text), ["\(ps4)/LargeMotor"])
        XCTAssertEqual(value("Type", inSection: "Pad2", of: text), ["AnalogController"])
        XCTAssertEqual(value("RDown", inSection: "Pad2", of: text), ["\(DuckStationPadConfig.deviceName(TestPads.dualSense))/+RightY"])

        // Guns take the ports over in a gun launch.
        writer.prepareForLaunch(of: game, lightGuns: true)
        XCTAssertEqual(value("Type", inSection: "Pad1", of: try XCTUnwrap(fs.string(atPath: file))), ["GunCon"])
        players = []
        writer.prepareForLaunch(of: game, lightGuns: false)
        XCTAssertFalse(fs.fileExists(atPath: file))
    }

    func testDuckStationPlugsInTheChosenController() {
        let global = "[Pad1]\nType = AnalogController\nLUp = SDL-old/-LeftY\n[Pad2]\nType = DigitalController\n"
        let text = DuckStationPadConfig.sections(
            players: [
                TestPads.player(1, TestPads.dualSense, console: ConsoleControllerCatalog.digitalPlayStationKey),
                TestPads.player(2, TestPads.dualShock4, console: "psx"),
            ],
            globalSettings: global
        ).joined(separator: "\n\n")
        XCTAssertEqual(value("Type", inSection: "Pad1", of: text), ["DigitalController"])
        XCTAssertEqual(value("LUp", inSection: "Pad1", of: text), [])
        XCTAssertEqual(value("Up", inSection: "Pad1", of: text).count, 1)
        XCTAssertEqual(value("Type", inSection: "Pad2", of: text), ["AnalogController"])
        XCTAssertEqual(value("LUp", inSection: "Pad2", of: text).count, 1)
    }

    /// DuckStation ignores a game file's bindings without the switch.
    func testDuckStationGunFileTurnsItsControllersOn() {
        let text = DuckStationGunConfigWriter.iniText(gun: .gunCon)
        XCTAssertEqual(value("UseGameSettingsForController", inSection: "ControllerPorts", of: text), ["true"])
    }

    // MARK: - PCSX2

    func testPCSX2ProfileKeepsGunsAndGameSettings() throws {
        let fs = FakeFS()
        let settings = """
        [Pad]
        MultitapPort1 = false

        [Pad1]
        Type = DualShock2
        AxisScale = 1.33
        Cross = SDL-0/FaceSouth
        RDown = SDL-0/+RightY & SDL-0/+RightX
        Pressure = SDL-0/Touchpad

        [Pad2]
        Type = None

        [USB1]
        Type = guncon2
        guncon2_Trigger = SDL-8/FaceSouth
        """
        fs.write("/p/inis/PCSX2.ini", settings)
        fs.write("/p/gamesettings/SLUS-20001_ABCD1234.ini", "[EmuCore/GS]\nupscale_multiplier = 3\n")
        let writer = PCSX2PadConfigWriter(root: URL(fileURLWithPath: "/p"), fileSystem: fs)
        XCTAssertEqual(writer.installForLaunch(serial: "SLUS-20001", players: []), [])
        let players = [
            TestPads.player(1, TestPads.dualSense, index: 1, console: "ps2", changes: ["button_cross": [.rightTrigger]]),
            TestPads.player(2, TestPads.dualShock4, index: 0, console: "ps2"),
        ]
        let arguments = writer.installForLaunch(serial: "SLUS-20001", players: players)
        XCTAssertEqual(arguments, ["-gamecfg", writer.gameConfigURL.path])
        let gameConfig = try XCTUnwrap(fs.string(atPath: writer.gameConfigURL.path))
        XCTAssertEqual(value("InputProfileName", inSection: "EmuCore", of: gameConfig), ["Mamer"])
        XCTAssertEqual(value("upscale_multiplier", inSection: "EmuCore/GS", of: gameConfig), ["3"])
        let profile = try XCTUnwrap(fs.string(atPath: writer.profileURL.path))
        XCTAssertEqual(value("Cross", inSection: "Pad1", of: profile), ["SDL-1/+RightTrigger"])
        XCTAssertEqual(value("RDown", inSection: "Pad1", of: profile), ["SDL-1/+RightY"])
        XCTAssertEqual(value("Pressure", inSection: "Pad1", of: profile), ["SDL-1/Touchpad"])
        XCTAssertEqual(value("AxisScale", inSection: "Pad1", of: profile), ["1.33"])
        XCTAssertEqual(value("Type", inSection: "Pad2", of: profile), ["DualShock2"])
        XCTAssertEqual(value("Cross", inSection: "Pad2", of: profile), ["SDL-0/FaceSouth"])
        XCTAssertEqual(value("guncon2_Trigger", inSection: "USB1", of: profile), ["SDL-8/FaceSouth"])
        XCTAssertEqual(fs.string(atPath: "/p/inis/PCSX2.ini"), settings, "the user's settings are not edited")
    }

    /// The player whose pad keeps its driver is always number 0.
    func testPCSX2PadOrderDoesNotDependOnTheListing() {
        for (senseIndex, shockIndex) in [(0, 1), (1, 0)] {
            let order = PCSX2PadOrder(players: [
                TestPads.player(1, TestPads.dualShock4, index: shockIndex, console: "ps2"),
                TestPads.player(2, TestPads.dualSense, index: senseIndex, console: "ps2"),
            ])
            XCTAssertEqual(order.players.map(\.index), [0, 1])
            XCTAssertEqual(order.hints, ["SDL_JOYSTICK_HIDAPI_PS5": "0"])
        }
        // A pad nobody chose must not take number 0 either.
        let alone = PCSX2PadOrder(players: [TestPads.player(1, TestPads.dualSense, index: 1, console: "ps2")])
        XCTAssertEqual(alone.players.map(\.index), [0])
        XCTAssertEqual(alone.hints, ["SDL_JOYSTICK_HIDAPI_PS4": "0"])
        XCTAssertEqual(PCSX2PadOrder(players: []).hints, [:])
    }

    // MARK: - RPCS3

    func testRPCS3ProfileReplacesOnlyThePlayersSlots() {
        let base = "Player 1 Input:\n  Handler: DualSense\nPlayer 3 Input:\n  Handler: Keyboard\n"
        let text = RPCS3PadProfiles.applying(
            [TestPads.player(1, TestPads.dualShock4, console: "ps3", changes: ["button_cross": [.north, .leftStickUp]])],
            to: base
        )
        XCTAssertTrue(text.hasPrefix("Player 1 Input:\n  Handler: SDL\n  Device: \"PS4 Controller 1\"\n"), text)
        XCTAssertTrue(text.contains("    Cross: \"North,LS Y+\"\n"))
        XCTAssertTrue(text.contains("    Right Stick Left: \"RS X-\"\n"))
        XCTAssertTrue(text.contains("Player 3 Input:\n  Handler: Keyboard"))
        XCTAssertFalse(text.contains("DualSense"))
    }

    // MARK: - MAME

    private func rows(_ type: String, in text: String) -> [String] {
        text.components(separatedBy: "<port type=\"\(type)\">").dropFirst().compactMap {
            $0.components(separatedBy: "<newseq type=\"standard\">").dropFirst().first?.components(separatedBy: "</newseq>").first
        }
    }

    func testMAMEPinsPadsAndKeepsKeyboardAndGuns() {
        let players = [
            TestPads.player(1, TestPads.dualSense, console: "arcade", changes: ["button_1": [.rightTrigger]]),
            TestPads.player(2, TestPads.dualShock4, console: "arcade"),
        ]
        // The guns' sticks hold 2 and 3, so player 2's pad moves on.
        let sticks = MAMEDeviceAssignment(player1Index: 2, player2Index: 3)
        var system = MAMEMappingConfig()
        system.gunSticks = sticks
        let text = MAMECtrlrConfig.contents(system: system, games: [:], pads: MAMEPadPorts(players: players, gunSticks: sticks))
        XCTAssertTrue(text.contains("<mapdevice device=\"\(TestPads.dualSense.guid)\" controller=\"JOYCODE_1\" />"))
        XCTAssertTrue(text.contains("<mapdevice device=\"\(TestPads.dualShock4.guid)\" controller=\"JOYCODE_4\" />"))
        XCTAssertTrue(text.contains("<mapdevice device=\"\(GunSDLIdentity.stickGuid(slot: 1))\" controller=\"JOYCODE_2\" />"))
        XCTAssertEqual(rows("P1_BUTTON1", in: text), ["JOYCODE_1_SLIDER2_NEG_SWITCH OR GUNCODE_1_BUTTON1 OR KEYCODE_LCONTROL"])
        XCTAssertEqual(rows("P2_JOYSTICK_UP", in: text), ["JOYCODE_4_YAXIS_UP_SWITCH OR JOYCODE_4_HAT1UP OR KEYCODE_I"])
        XCTAssertEqual(rows("COIN2", in: text), ["JOYCODE_4_SELECT OR KEYCODE_6"])
        XCTAssertNotNil(try? XMLDocument(xmlString: text))
    }

    func testMAMEPortOverridesBeatPadLayouts() {
        let pads = MAMEPadPorts(players: [TestPads.player(1, TestPads.dualSense, console: "arcade")], gunSticks: nil)
        let text = MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(), games: [:], globalPorts: MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_Z"]), pads: pads
        )
        XCTAssertEqual(rows("P1_BUTTON1", in: text), ["KEYCODE_Z"])
    }
}

/// The screen, driven without a pad.
@MainActor
final class PadLayoutSheetTests: XCTestCase {
    private final class FakePadMonitor: PadPressMonitor {
        var onChange: ((PadState) -> Void)?
        func start() {}
        func stop() {}
    }

    func testPickingAnInputAndPressingThePadBindsItOnceAndSaves() throws {
        let fs = FakeFS()
        let store = PadLayoutStore(
            paths: AppPaths(supportDirectory: URL(fileURLWithPath: "/s"), cacheDirectory: URL(fileURLWithPath: "/c")), fs: fs
        )
        let monitor = FakePadMonitor()
        let scope = PadLayoutScope.console(key: "psx")
        let sheet = PadLayoutSheetController(
            subject: .init(scope: scope, title: "T", playerCount: 2),
            store: store, monitor: monitor, listPads: { [] }
        )
        _ = sheet.view
        sheet.choose(TestPads.dualSense.reference)
        let cross = try XCTUnwrap(sheet.editor?.inputs.first { $0.id == "button_cross" })
        sheet.select(cross)
        // Another player's kind of pad must not bind anything here.
        monitor.onChange?(PadState(pressed: [.dualShock4: [.west]]))
        XCTAssertEqual(sheet.editor?.controls(for: cross), [.south])
        monitor.onChange?(PadState(pressed: [.dualSense: [.north]]))
        XCTAssertEqual(sheet.editor?.controls(for: cross), [.north])
        monitor.onChange?(PadState(pressed: [.dualSense: [.east]]))
        XCTAssertEqual(sheet.editor?.controls(for: cross), [.north], "trying buttons afterwards changes nothing")
        XCTAssertNil(store.pad(forPlayer: 1), "nothing is stored before Save")
        sheet.save(nil)
        XCTAssertEqual(store.pad(forPlayer: 1), TestPads.dualSense.reference)
        XCTAssertEqual(store.bindings(for: scope, player: 1, family: .dualSense)["button_cross"], [.north])
    }

    func testSwitchingThePlayStationControllerSwapsInputsAndGoesBackToTheSystems() throws {
        let store = PadLayoutStore(
            paths: AppPaths(supportDirectory: URL(fileURLWithPath: "/s"), cacheDirectory: URL(fileURLWithPath: "/c")), fs: FakeFS()
        )
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        let scope = PadLayoutScope.game(id: "duckstation:g", consoleKey: "psx")
        let digital = ConsoleControllerCatalog.digitalPlayStationKey
        func makeSheet() -> PadLayoutSheetController {
            let sheet = PadLayoutSheetController(
                subject: .init(scope: scope, title: "T", playerCount: 2),
                store: store, monitor: FakePadMonitor(), listPads: { [] }
            )
            _ = sheet.view
            return sheet
        }
        let sheet = makeSheet()
        let stick = try XCTUnwrap(sheet.editor?.inputs.first { $0.id == "stick_left.up" })
        XCTAssertEqual(stick.controlID, "stick_left", "the sticks are on the model")
        sheet.select(stick)
        sheet.chooseController(digital)
        XCTAssertEqual(sheet.editor?.inputs.contains { $0.id.hasPrefix("stick") }, false)
        XCTAssertNil(sheet.selectedInput, "the digital pad has no such input")
        XCTAssertEqual(store.controllerKey(for: scope, player: 1), "psx", "nothing is stored before Save")
        sheet.save(nil)
        XCTAssertEqual(store.controllerKey(for: scope, player: 1), digital)

        let again = makeSheet()
        again.restore(nil)
        again.save(nil)
        XCTAssertEqual(store.controllerKey(for: scope, player: 1), "psx")
        XCTAssertFalse(store.hasChanges(for: scope))
    }
}
