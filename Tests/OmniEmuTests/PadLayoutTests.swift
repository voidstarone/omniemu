import XCTest
@testable import OmniEmu

/// The pads tests play with. GUIDs are real ones; serials are invented.
enum TestPads {
    /// The built-in player as it runs a PlayStation.
    static let builtInPlayStation = PadEmulator.emulator(id: BackendID.libretro, consoleKey: "psx")!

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

private func input(_ id: String, of editor: PadLayoutEditor) throws -> ConsoleInput {
    try XCTUnwrap(editor.inputs.first { $0.id == id })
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
            // The Wii's motions outnumber a pad's controls.
            for (input, controls) in ConsoleInputCatalog.defaultBindings(forConsoleKey: key)
            where !input.hasPrefix("tilt.") && !input.hasPrefix("swing.") {
                // The 5200 has more buttons than a pad; these two double others.
                if key == "a5200", input.hasPrefix("button_fire"), input.hasSuffix("right") { continue }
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

    private func makeEditor(_ key: String) -> PadLayoutEditor {
        let defaults = ConsoleInputCatalog.defaultBindings(forConsoleKey: key)
        return PadLayoutEditor(
            inputs: ConsoleInputCatalog.inputs(forConsoleKey: key), inherited: defaults, bindings: defaults
        )
    }

    func testAssigningTakesTheButtonFromTheInputThatHadIt() throws {
        var editor = makeEditor("ps2")
        let cross = try input("button_cross", of: editor), circle = try input("button_circle", of: editor)
        XCTAssertEqual(editor.assign(.east, to: cross), [cross])
        XCTAssertEqual(editor.controls(for: cross), [.east])
        XCTAssertEqual(editor.controls(for: circle), [])
        XCTAssertTrue(editor.isChanged(cross))
        editor.add(.leftShoulder, to: cross)
        XCTAssertEqual(editor.controls(for: cross), [.east, .leftShoulder])
        editor.clear(cross)
        XCTAssertEqual(editor.controls(for: cross), [])
        editor.restore()
        XCTAssertEqual(editor.bindings, ConsoleInputCatalog.defaultBindings(forConsoleKey: "ps2"))
    }

    func testOnePushOfTheDPadSetsAllFourDirections() throws {
        var editor = makeEditor("ps2")
        let down = try input("stick_left.down", of: editor)
        // Directions line up even when another one was asked for.
        XCTAssertEqual(editor.assign(.dpadUp, to: down).count, 4)
        XCTAssertEqual(editor.controls(for: try input("stick_left.up", of: editor)), [.dpadUp])
        XCTAssertEqual(editor.controls(for: down), [.dpadDown])
        XCTAssertEqual(editor.controls(for: try input("stick_left.right", of: editor)), [.dpadRight])
        XCTAssertEqual(editor.controls(for: try input("dpad_left", of: editor)), [])
        XCTAssertEqual(editor.controls(for: try input("stick_left.press", of: editor)), [.leftStickPress])
    }

    func testOnePushOfAStickSetsTheOppositeDirectionToo() throws {
        var editor = makeEditor("ps2")
        let up = try input("dpad_up", of: editor)
        XCTAssertEqual(editor.assign(.rightStickRight, to: up).map(\.id), ["dpad_up", "dpad_down"])
        XCTAssertEqual(editor.controls(for: try input("dpad_down", of: editor)), [.rightStickLeft])
        XCTAssertEqual(editor.controls(for: try input("dpad_left", of: editor)), [.dpadLeft])
        // Named after a side, but a button.
        let shoulder = try input("shoulder_left", of: editor)
        XCTAssertEqual(editor.assign(.leftStickUp, to: shoulder), [shoulder])
    }

    func testControlListGroupsInputsAndKeepsThemAll() throws {
        for key in PadEmulator.all.flatMap(\.consoleKeys) {
            let inputs = ConsoleInputCatalog.inputs(forConsoleKey: key)
            XCTAssertEqual(Set(ControlList(inputs: inputs).inputs.map(\.id)), Set(inputs.map(\.id)), key)
        }
        let list = ControlList(inputs: ConsoleInputCatalog.inputs(forConsoleKey: "ps2"))
        XCTAssertEqual(list.groups.map(\.headline), ["D-pad", "Left Stick", "Right Stick", nil, nil, nil])
        XCTAssertEqual(list.groups[1].rows.map(\.label), ["Up", "Down", "Left", "Right", "Press"])
        XCTAssertNil(list.input(after: [try XCTUnwrap(list.inputs.last)]))
    }

    func testReaderTakesOnePressAtATime() {
        var reader = PadPressReader()
        let south = PadPress(family: .dualSense, control: .south)
        XCTAssertEqual(reader.read(PadState(pressed: [.dualSense: [.south]])), south)
        XCTAssertNil(reader.read(PadState(pressed: [.dualSense: [.south, .east]])))
        XCTAssertNil(reader.read(PadState(pressed: [.dualSense: [.east]])), "ignored until let go")
        XCTAssertNil(reader.read(PadState()))
        XCTAssertEqual(reader.read(PadState(pressed: [.dualSense: [.east]]))?.control, .east)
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
        let finder = PadFinderImpl(
            runner: runner, fs: fs, helper: URL(fileURLWithPath: "/helper"), systemPads: NoPads(), environment: .empty
        )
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
        XCTAssertEqual(value("InputProfileName", inSection: "EmuCore", of: gameConfig), ["OmniEmu"])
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
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: [:], pads: MAMEPadPorts(players: players))
        XCTAssertTrue(text.contains("<mapdevice device=\"\(TestPads.dualSense.guid)\" controller=\"JOYCODE_1\" />"))
        XCTAssertTrue(text.contains("<mapdevice device=\"\(TestPads.dualShock4.guid)\" controller=\"JOYCODE_2\" />"))
        XCTAssertTrue(text.contains("<mapdevice device=\"\(GunSDLIdentity.stickGuid(slot: 1))\" controller=\"JOYCODE_13\" />"))
        XCTAssertEqual(rows("P1_BUTTON1", in: text), ["JOYCODE_1_SLIDER2_NEG_SWITCH OR GUNCODE_1_BUTTON1 OR KEYCODE_LCONTROL"])
        XCTAssertEqual(rows("P2_JOYSTICK_UP", in: text), ["JOYCODE_2_YAXIS_UP_SWITCH OR JOYCODE_2_HAT1UP OR KEYCODE_I"])
        XCTAssertEqual(rows("COIN2", in: text), ["JOYCODE_2_SELECT OR KEYCODE_6 OR JOYCODE_14_SELECT"])
        XCTAssertNotNil(try? XMLDocument(xmlString: text))
    }

    func testMAMEPortOverridesBeatPadLayouts() {
        let pads = MAMEPadPorts(players: [TestPads.player(1, TestPads.dualSense, console: "arcade")])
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

    private final class FakeGunMonitor: GunPressMonitor {
        var connectedSlots: Set<Int> = [1]
        var onConnectionChange: (() -> Void)?
        var onChange: (([Int: Set<PadControl>]) -> Void)?
        func start() {}
        func stop() {}
    }

    private func makeStore() -> PadLayoutStore {
        PadLayoutStore(
            paths: AppPaths(supportDirectory: URL(fileURLWithPath: "/s"), cacheDirectory: URL(fileURLWithPath: "/c")), fs: FakeFS()
        )
    }

    private func makePane(
        _ scopes: PadLayoutScope..., store: PadLayoutStore, monitor: PadPressMonitor? = nil
    ) throws -> ControlsPaneController {
        let name = "PadLayoutTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let pane = ControlsPaneController(
            subjects: scopes.map { .init(scope: $0, title: "T", playerCount: 2, listPads: { [] }) },
            store: store, services: .fake(monitor: monitor ?? FakePadMonitor(), defaults: defaults)
        )
        _ = pane.view
        return pane
    }

    func testOnlyTheChosenInputIsSetUnlessTheUserWantsToGoOn() throws {
        let store = makeStore(), monitor = FakePadMonitor()
        let pane = try makePane(.console(key: "psx"), store: store, monitor: monitor)
        func press(_ control: PadControl) {
            monitor.onChange?(PadState(pressed: [.dualSense: [control]]))
            monitor.onChange?(PadState())
        }
        func bindings() -> PadBindings { store.bindings(for: .console(key: "psx"), player: 1, family: .dualSense) }
        pane.choose(TestPads.dualSense.reference)
        XCTAssertEqual(pane.continueCheckbox.state, .off)
        let cross = try input("button_cross", of: XCTUnwrap(pane.editor))
        pane.select(cross)
        press(.north)
        XCTAssertEqual(bindings()["button_cross"], [.north])
        XCTAssertNil(pane.selectedInput)
        let before = bindings()
        press(.west)
        XCTAssertEqual(bindings(), before, "nothing is chosen any more")

        pane.continueCheckbox.performClick(nil)
        pane.select(cross)
        press(.south)
        XCTAssertEqual(pane.selectedInput?.id, "button_circle")
        pane.continueCheckbox.performClick(nil)
        press(.east)
        XCTAssertNil(pane.selectedInput)
    }

    func testPressingThePadSavesAtOnceAndMovesToTheNextInput() throws {
        let store = makeStore(), monitor = FakePadMonitor()
        let scope = PadLayoutScope.console(key: "psx")
        let pane = try makePane(scope, store: store, monitor: monitor)
        func press(_ family: PadFamily, _ control: PadControl) {
            monitor.onChange?(PadState(pressed: [family: [control]]))
            monitor.onChange?(PadState())
        }
        pane.choose(TestPads.dualSense.reference)
        pane.continueCheckbox.performClick(nil)
        press(.dualSense, .north)
        XCTAssertFalse(store.hasChanges(for: scope), "nothing was chosen")

        let cross = try input("button_cross", of: XCTUnwrap(pane.editor))
        pane.toggle(cross)
        press(.dualSense, .north)
        XCTAssertEqual(store.bindings(for: scope, player: 1, family: .dualSense)["button_cross"], [.north])
        XCTAssertEqual(pane.selectedInput?.id, "button_circle")

        // One push sets the whole d-pad and moves past it.
        pane.select(try input("dpad_up", of: XCTUnwrap(pane.editor)))
        press(.dualSense, .dpadUp)
        XCTAssertEqual(pane.selectedInput?.id, "stick_left.up")

        pane.toggle(try XCTUnwrap(pane.selectedInput))
        XCTAssertNil(pane.selectedInput, "choosing it again lets go")
    }

    /// A gun is set by its own buttons, whatever pads are around, and each
    /// gun is always the same player's.
    func testGunsAreSetByTheirOwnButtons() throws {
        let store = makeStore(), monitor = FakePadMonitor(), guns = FakeGunMonitor()
        let name = "PadLayoutTests.guns"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let game = PadLayoutScope.game(id: "duckstation:tc", consoleKey: "psx")
        let gunCon = ConsoleGunCatalog.gunConKey, justifier = ConsoleGunCatalog.playStationJustifierKey
        let pane = ControlsPaneController(
            subjects: [.init(scope: game, title: "T", playerCount: 2, listPads: { [] }, guns: [gunCon, justifier])],
            store: store, services: .fake(monitor: monitor, guns: guns, defaults: defaults)
        )
        _ = pane.view
        func shoot(_ slot: Int, _ control: PadControl) {
            guns.onChange?([slot: [control]])
            guns.onChange?([:])
        }
        XCTAssertEqual(pane.editor?.controls(for: try input("button_b", of: XCTUnwrap(pane.editor))), [.control(.north)])

        pane.toggle(try input("button_a", of: XCTUnwrap(pane.editor)))
        monitor.onChange?(PadState(pressed: [.dualSense: [.south]]))
        monitor.onChange?(PadState())
        XCTAssertEqual(pane.selectedInput?.id, "button_a", "a pad cannot work the gun")
        shoot(2, .leftShoulder)
        XCTAssertEqual(pane.player, 2)
        XCTAssertEqual(store.gunLayouts(of: gunCon, for: nil)[2]?.buttons(for: "button_a"), [.faceEast], "only this game")
        let changed = store.bindings(for: game.playedWith(gunCon), player: 2, kind: .gun(slot: 2))["button_a"]
        XCTAssertEqual(changed, [.control(.leftShoulder)])
        XCTAssertTrue(store.hasChanges(for: game))

        pane.chooseController(justifier)
        XCTAssertNoThrow(try input("button_back", of: XCTUnwrap(pane.editor)))
        XCTAssertEqual(store.controllerKey(for: game, player: 2), "psx", "the pad controller is as it was")
        pane.chooseController(gunCon)
        pane.restore()
        XCTAssertFalse(store.hasChanges(for: game))
    }

    func testGunCatalogHoldsTogether() {
        let guns = ConsoleGunCatalog.guns
        XCTAssertEqual(Set(guns.map(\.key)).count, guns.count)
        for emulator in GunEmulator.all {
            for key in emulator.consoleKeys { XCTAssertFalse(ConsoleGunCatalog.keys(forConsoleKey: key).isEmpty, key) }
        }
        for gun in guns {
            // Every button a gun starts with is one the players' guns have.
            for control in gun.defaults.values.joined() {
                XCTAssertNotNil(control.padControl.flatMap(GunPadButton.init), gun.key)
            }
            XCTAssertNil(ConsoleCatalog.all.first { $0.key == gun.key })
        }
        XCTAssertEqual(
            GunEmulator.gunKeys(for: .fixture(title: "Die Hard Trilogy", emulatorID: "duckstation", consoleKey: "psx", isLightGun: true)),
            [ConsoleGunCatalog.playStationJustifierKey, ConsoleGunCatalog.gunConKey]
        )
        XCTAssertEqual(
            GunEmulator.gunKeys(for: .fixture(title: "Duck Hunt", emulatorID: "libretro", consoleKey: "nes", isLightGun: true)),
            [ConsoleGunCatalog.zapperKey]
        )
        XCTAssertEqual(GunEmulator.gunKeys(for: .fixture(title: "Tetris", emulatorID: "libretro", consoleKey: "nes")), [])
    }

    func testPressingAnotherPlayersPadSwitchesToThem() throws {
        let store = makeStore(), monitor = FakePadMonitor()
        let scope = PadLayoutScope.console(key: "psx")
        let pane = try makePane(scope, store: store, monitor: monitor)
        pane.choose(TestPads.dualSense.reference)
        let cross = try input("button_cross", of: XCTUnwrap(pane.editor))
        pane.select(cross)
        monitor.onChange?(PadState(pressed: [.dualShock4: [.west]]))
        XCTAssertEqual(pane.player, 1, "that pad is not known to be connected")
        monitor.onChange?(PadState())

        pane.show(connected: [TestPads.dualSense.reference, TestPads.dualShock4.reference])
        monitor.onChange?(PadState(pressed: [.dualShock4: [.west]]))
        XCTAssertEqual(pane.player, 2)
        XCTAssertEqual(store.pad(forPlayer: 2), TestPads.dualShock4.reference)
        XCTAssertEqual(store.bindings(for: scope, player: 2, family: .dualShock4)["button_cross"], [.west])
        XCTAssertEqual(store.bindings(for: scope, player: 1, family: .dualSense)["button_cross"], [.south])
    }

    func testPadsGoByTheNameTheUserGaveThem() throws {
        let store = makeStore()
        let pane = try makePane(.console(key: "psx"), store: store)
        func titles(_ view: NSView) -> [String] {
            ((view as? NSPopUpButton)?.itemTitles ?? []) + view.subviews.flatMap(titles)
        }
        let pad = TestPads.dualSense.reference
        pane.show(connected: [pad], ownNames: ["aabb01": "Blue Controller"])
        XCTAssertTrue(titles(pane.view).contains("Blue Controller"))
        pane.show(connected: [pad], ownNames: ["aabb01": pad.name])
        XCTAssertTrue(titles(pane.view).contains(pad.title), "nobody renamed it")
    }

    func testSwitchingThePlayStationControllerSwapsInputsAndGoesBackToTheSystems() throws {
        let store = makeStore()
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        let scope = PadLayoutScope.game(id: "duckstation:g", consoleKey: "psx")
        let digital = ConsoleControllerCatalog.digitalPlayStationKey
        let pane = try makePane(scope, store: store)
        pane.select(try input("stick_left.up", of: XCTUnwrap(pane.editor)))
        pane.chooseController(digital)
        XCTAssertEqual(pane.editor?.inputs.contains { $0.id.hasPrefix("stick") }, false)
        XCTAssertNil(pane.selectedInput, "the digital pad has no such input")
        XCTAssertEqual(store.controllerKey(for: scope, player: 1), digital)
        pane.restore()
        XCTAssertEqual(store.controllerKey(for: scope, player: 1), "psx")
        XCTAssertFalse(store.hasChanges(for: scope))
    }

    func testStageFindsInputsWhereTheyAreDrawn() throws {
        let descriptor = try XCTUnwrap(ConsoleControllerCatalog.controller(forConsoleKey: "ps2"))
        let model = ControllerModelView(descriptor: descriptor, bundle: .omniEmu)
        model.translatesAutoresizingMaskIntoConstraints = true
        model.frame = NSRect(x: 0, y: 0, width: 500, height: 450)
        let ids = ConsoleInputCatalog.inputs(forConsoleKey: "ps2").map(\.id)
        for id in ["button_cross", "dpad_left", "stick_left.up", "stick_right.press"] {
            let point = try XCTUnwrap(model.point(forInputID: id))
            XCTAssertTrue(model.bounds.contains(point), id)
            XCTAssertEqual(model.inputID(at: point, among: ids), id)
        }
        XCTAssertNil(model.inputID(at: NSPoint(x: 2, y: 2), among: ids), "beside the model")
    }

    func testWiiControllersSwapInputsAndMotionsLeaveTheButtonsAlone() throws {
        let store = makeStore()
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        let scope = PadLayoutScope.console(key: "wii")
        let pane = try makePane(scope, store: store)
        for key in ConsoleControllerCatalog.controllerKeys(forConsoleKey: "wii") {
            pane.chooseController(key)
            XCTAssertEqual(store.controllerKey(for: scope, player: 1), key)
            let ids = ConsoleInputCatalog.inputs(forConsoleKey: key).map(\.id)
            XCTAssertEqual(pane.editor?.inputs.map(\.id), ids)

            let model = ControllerModelView(
                descriptor: try XCTUnwrap(ConsoleControllerCatalog.controller(forConsoleKey: key)), bundle: .omniEmu
            )
            model.translatesAutoresizingMaskIntoConstraints = true
            model.frame = NSRect(x: 0, y: 0, width: 600, height: 450)
            for id in ["dpad_up", "dpad_left", "button_a", "button_1", "button_home", "button_plus"] where ids.contains(id) {
                let point = try XCTUnwrap(model.point(forInputID: id), "\(key) \(id)")
                XCTAssertEqual(model.inputID(at: point, among: ids), id, key)
            }
            for id in ids {
                XCTAssertNotNil(model.point(forInputID: id), "\(key) \(id)")
            }
        }
    }
}
