import XCTest
@testable import OmniEmu

private extension TestPads {
    /// SDL's mapping for a DualShock 4 through its own driver.
    static let dualShock4Mapping = "05008fe54c050000c405000000016800,PS4 Controller,a:b0,b:b1,x:b2,y:b3,back:b4,guide:b5,"
        + "start:b6,leftstick:b7,rightstick:b8,leftshoulder:b9,rightshoulder:b10,dpup:b11,dpdown:b12,dpleft:b13,"
        + "dpright:b14,leftx:a0,lefty:a1,rightx:a2,righty:a3,lefttrigger:a4,righttrigger:a5,touchpad:b15,"

    static var numberedDualShock4: ConnectedPad {
        var pad = dualShock4
        pad.joystick = JoystickShape(axisCount: 6, buttonCount: 16, hatCount: 0, mapping: dualShock4Mapping)
        return pad
    }

    /// A Logitech G29 as SDL's own driver for it reports it.
    static let g29 = ConnectedPad(
        guid: "030000006d0400004fc2000000006800", name: "Logitech G29 Driving Force Racing Wheel",
        serial: nil, type: 0, playerIndex: -1, isGamepad: false,
        joystick: JoystickShape(axisCount: 4, buttonCount: 25, hatCount: 1)
    )

    /// A player with the layout their device starts with.
    static func driver(_ player: Int, _ pad: ConnectedPad, index: Int = 0, _ controller: String, changes: PadBindings = [:]) -> PlayerPad {
        PlayerPad(
            player: player, controllerKey: controller, pad: pad, index: index, nameOrdinal: 1,
            bindings: ConsoleInputCatalog.defaultBindings(forConsoleKey: controller, kind: pad.reference.kind)
                .merging(changes) { _, new in new }
        )
    }
}

private enum Wheel {
    static let arcade = ConsoleControllerCatalog.arcadeWheelKey
    static let arcadeClutch = ConsoleControllerCatalog.arcadeClutchWheelKey
    static let ps2 = ConsoleControllerCatalog.drivingForceKey
    static let ps2Pro = ConsoleControllerCatalog.drivingForceProKey
    static let ps3 = ConsoleControllerCatalog.logitechG27Key
    static let neGcon = ConsoleControllerCatalog.neGconKey
}

// MARK: - Model

final class AnalogInputTests: XCTestCase {
    func testTwoHalvesOfAnAxisSteerAsOne() {
        let stick = TwoWayBinding(decrease: [.leftStickLeft, .dpadLeft], increase: [.dpadRight, .leftStickRight])
        XCTAssertEqual(stick.axes, [.init(axis: .pad(.leftX), isReversed: false)])
        XCTAssertEqual(stick.decrease, [.dpadLeft])
        XCTAssertEqual(stick.increase, [.dpadRight])
        let reversed = TwoWayBinding(decrease: [.rightStickDown], increase: [.rightStickUp])
        XCTAssertEqual(reversed.axes, [.init(axis: .pad(.rightY), isReversed: true)])
        // Halves of different sticks and the triggers do not make an axis.
        XCTAssertEqual(TwoWayBinding(decrease: [.leftStickLeft], increase: [.rightStickRight]).axes, [])
        XCTAssertEqual(TwoWayBinding(decrease: [.leftTrigger], increase: [.rightTrigger]).axes, [])
        let wheel = TwoWayBinding(
            decrease: [.joystick(.axis(0, .negativeHalf))], increase: [.joystick(.axis(0, .positiveHalf))]
        )
        XCTAssertEqual(wheel.axes, [.init(axis: .joystick(0), isReversed: false)])
    }

    func testInputsKeepTheirSavedNames() throws {
        for control in PadControl.allCases {
            XCTAssertEqual(PadInput(rawValue: control.rawValue), .control(control))
        }
        let numbered: [String: JoystickInput] = [
            "button12": .button(12), "hat0left": .hat(0, .left), "axis0-": .axis(0, .negativeHalf),
            "axis1+": .axis(1, .positiveHalf), "axis2": .axis(2, .full), "axis3~": .axis(3, .fullInverted),
        ]
        for (text, input) in numbered {
            XCTAssertEqual(PadInput(rawValue: text), .joystick(input))
            XCTAssertEqual(PadInput.joystick(input).rawValue, text)
        }
        for text in ["", "axis", "button-1", "button1x", "hat0sideways", "axis1?"] {
            XCTAssertNil(PadInput(rawValue: text), text)
        }
        let bindings: PadBindings = ["steering.left": [.leftStickLeft, .joystick(.axis(0, .negativeHalf))]]
        let json = try JSONEncoder().encode(bindings)
        XCTAssertEqual(String(decoding: json, as: UTF8.self), #"{"steering.left":["leftStickLeft","axis0-"]}"#)
        XCTAssertEqual(try JSONDecoder().decode(PadBindings.self, from: json), bindings)
    }

    func testMappingGivesAGamepadsJoystickNumbers() {
        let mapping = SDLGamepadMapping(TestPads.dualShock4Mapping)
        XCTAssertEqual(mapping.input(for: PadAxis.leftX), .axis(0, isReversed: false))
        XCTAssertEqual(mapping.input(for: PadAxis.rightTrigger), .axis(5, isReversed: false))
        XCTAssertEqual(mapping.input(for: PadControl.dpadLeft), .button(13))
        XCTAssertNil(mapping.input(for: PadControl.leftStickLeft))
        let other = SDLGamepadMapping("guid,Pad,leftx:a2~,dpup:h0.1,dpleft:h0.8,lefttrigger:b6,")
        XCTAssertEqual(other.input(for: PadAxis.leftX), .axis(2, isReversed: true))
        XCTAssertEqual(other.input(for: PadControl.dpadLeft), .hat(0, .left))
        XCTAssertEqual(other.input(for: PadAxis.leftTrigger), .button(6))
    }
}

/// Reading a wheel nobody here owns: everything runs on made-up readings.
final class JoystickInputTests: XCTestCase {
    private func reading(steering: Int = 0, gas: Int = 32767, buttons: Set<Int> = [], hat: Int = 0) -> JoystickReading {
        JoystickReading(
            vendorID: 0x046D, productID: 0xC24F,
            axes: [.init(rest: 0, value: steering), nil, .init(rest: 32767, value: gas)],
            buttons: (0..<25).map(buttons.contains), hats: [hat]
        )
    }

    private let model = JoystickModel(vendorID: 0x046D, productID: 0xC24F)

    func testPedalsAreWholeAxesAndSteeringHasTwoWays() {
        var tracker = JoystickPressTracker()
        XCTAssertEqual(tracker.update(with: [reading()])[model], [])
        XCTAssertEqual(tracker.update(with: [reading(steering: -4000)])[model], [], "a nudge")
        XCTAssertEqual(tracker.update(with: [reading(steering: -9000)])[model], [.axis(0, .negativeHalf)])
        XCTAssertEqual(tracker.update(with: [reading(steering: -6000)])[model], [.axis(0, .negativeHalf)], "still held")
        XCTAssertEqual(tracker.update(with: [reading(steering: 9000)])[model], [.axis(0, .positiveHalf)])
        XCTAssertEqual(tracker.update(with: [reading(gas: -20000)])[model], [.axis(2, .fullInverted)])
        XCTAssertEqual(tracker.update(with: [reading(buttons: [5], hat: 9)])[model], [.button(5), .hat(0, .up), .hat(0, .left)])
        XCTAssertEqual(tracker.update(with: []), [:])
    }

    func testHelperOutputIsRead() throws {
        let line = #"[{"vendorID":1133,"productID":49743,"axes":[{"rest":0,"value":5},null],"buttons":[true],"hats":[1]}]"#
        let readings = try XCTUnwrap(JoystickReading.list(fromLine: line))
        XCTAssertEqual(readings.first?.model, model)
        XCTAssertEqual(readings.first?.axes, [.init(rest: 0, value: 5), nil])
        XCTAssertNil(JoystickReading.list(fromLine: "SDL says hello"))
    }

    func testKnownWheelsStartWithTheirOwnControls() {
        let kind = PadKind.joystick(model)
        let bindings = ConsoleInputCatalog.defaultBindings(forConsoleKey: Wheel.ps3, kind: kind)
        XCTAssertEqual(bindings["steering.left"], [.joystick(.axis(0, .negativeHalf))])
        XCTAssertEqual(bindings["pedal_gas"], [.joystick(.axis(2, .fullInverted))])
        XCTAssertEqual(bindings["pedal_clutch"], [.joystick(.axis(1, .fullInverted))])
        XCTAssertEqual(bindings["gear_6"], [.joystick(.button(17))])
        XCTAssertEqual(bindings["trigger_right"], [.joystick(.button(6))])
        for (input, own) in bindings { XCTAssertFalse(own.isEmpty, input) }
        XCTAssertEqual(kind.label(for: .joystick(.axis(2, .fullInverted))), "Gas pedal")
        // Of an unknown one no pedal is guessed.
        let unknown = PadKind.joystick(JoystickModel(vendorID: 1, productID: 2))
        let guesses = ConsoleInputCatalog.defaultBindings(forConsoleKey: Wheel.arcade, kind: unknown)
        XCTAssertEqual(guesses["steering.right"], [.joystick(.axis(0, .positiveHalf))])
        XCTAssertEqual(guesses["pedal_gas"], [])
        XCTAssertEqual(unknown.label(for: .joystick(.axis(2, .full))), "Axis 3")
    }

    func testGunsAreNotOfferedAsJoysticks() {
        XCTAssertTrue(TestPads.g29.isPlayable)
        XCTAssertTrue(TestPads.g29.reference.isJoystick)
        XCTAssertFalse(TestPads.dualSense.reference.isJoystick)
        var gun = TestPads.g29
        gun.guid = "03000000830400005057000000006800"
        XCTAssertFalse(gun.isPlayable)
        var bare = TestPads.g29
        bare.joystick = JoystickShape(axisCount: 0, buttonCount: 0, hatCount: 0)
        XCTAssertFalse(bare.isPlayable)
    }
}

// MARK: - Choosing

@MainActor
final class WheelLayoutTests: XCTestCase {
    private let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/support"), cacheDirectory: URL(fileURLWithPath: "/cache"))

    /// Every input of the new controllers must reach its emulator, and
    /// nothing else may be named.
    func testEveryInputHasAnEmulatorName() throws {
        let ps3 = RPCS3WheelConfigWriter.pedalNames.merging(RPCS3WheelConfigWriter.buttonNames) { $1 }
        let names: [String: Set<String>] = [
            Wheel.neGcon: Set(DuckStationPadConfig.neGconInputNames.keys),
            Wheel.ps2: try XCTUnwrap(PCSX2Wheel.wheel(forController: Wheel.ps2)).inputIDs,
            Wheel.ps2Pro: try XCTUnwrap(PCSX2Wheel.wheel(forController: Wheel.ps2Pro)).inputIDs,
            Wheel.ps3: Set(ps3.keys).union(["steering.left", "steering.right"]),
        ]
        for (key, expected) in names {
            let inputs = ConsoleInputCatalog.inputs(forConsoleKey: key).map(\.id)
            XCTAssertEqual(Set(inputs), expected, key)
            XCTAssertEqual(Set(ControlList(inputs: ConsoleInputCatalog.inputs(forConsoleKey: key)).inputs.map(\.id)), expected, key)
        }
        // The arcade's go by port type.
        let pads = MAMEPadPorts(players: [TestPads.driver(1, TestPads.dualSense, Wheel.arcade)])
        XCTAssertEqual(pads.analogRows.map(\.port), [
            "P1_PADDLE", "P1_DIAL", "P1_POSITIONAL", "P1_AD_STICK_X", "P1_PEDAL", "P1_PEDAL2",
        ])
        let clutch = MAMEPadPorts(players: [TestPads.driver(1, TestPads.dualSense, Wheel.arcadeClutch)])
        XCTAssertEqual(clutch.analogRows.map(\.port), pads.analogRows.map(\.port) + ["P1_PEDAL3"])
        XCTAssertEqual(Set(pads.portTypes), Set((1...10).map { "P1_BUTTON\($0)" } + ["START1", "COIN1"]))
    }

    /// What a gamepad has no control for starts empty; nothing is on two
    /// inputs at once.
    func testAGamepadCanDriveEveryWheel() {
        for key in [Wheel.arcade, Wheel.arcadeClutch, Wheel.ps2, Wheel.ps2Pro, Wheel.ps3, Wheel.neGcon] {
            let bindings = ConsoleInputCatalog.defaultBindings(forConsoleKey: key)
            let used = bindings.values.flatMap { $0 }
            XCTAssertEqual(used.count, Set(used).count, key)
            let empty = bindings.filter(\.value.isEmpty).keys
            XCTAssertTrue(empty.allSatisfy { id in
                id == "pedal_clutch" || id == "button_plus" || id == "button_minus" || id.hasPrefix("gear_") || id.contains("dial")
            }, "\(key): \(empty.sorted())")
        }
    }

    func testOldLayoutFilesLoadAndKeepTheirForm() throws {
        let fs = FakeFS()
        fs.write("/support/pad-layouts.json", """
        {"pads":{"1":{"vendorID":1356,"productID":3302,"serial":"aabb01","family":"dualSense","name":"DualSense"}},\
        "games":{},"consoles":{"ps2":{"1":{"dualSense":{"button_cross":["north","leftStickUp"]}}}}}
        """)
        let store = PadLayoutStore(paths: paths, fs: fs)
        XCTAssertEqual(store.pad(forPlayer: 1)?.isJoystick, false)
        XCTAssertEqual(
            store.bindings(for: .console(key: "ps2"), player: 1, family: .dualSense)["button_cross"], [.north, .leftStickUp]
        )
        store.setPad(store.pad(forPlayer: 1), forPlayer: 1, playing: "ps2")
        let saved = try XCTUnwrap(fs.string(atPath: "/support/pad-layouts.json"))
        XCTAssertFalse(saved.contains("joystick"), "nothing new for players with gamepads")
    }

    private struct FakeFinder: PadFinder {
        var pads: [ConnectedPad]
        func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { pads }
    }

    /// A wheel stands in for one controller; the gamepad stays for the rest.
    func testAWheelIsUsedForItsControllerOnly() {
        let fs = FakeFS()
        let store = PadLayoutStore(paths: paths, fs: fs)
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        store.setPad(TestPads.g29.reference, forPlayer: 1, playing: Wheel.ps2)
        let game = TestPads.game(emulator: BackendID.pcsx2, console: "ps2")
        let layouts = PadLaunchLayoutsImpl(
            store: PadLayoutStore(paths: paths, fs: fs), finder: FakeFinder(pads: [TestPads.g29, TestPads.dualSense])
        )
        XCTAssertEqual(layouts.players(for: game, emulator: .pcsx2, executable: "/p").map(\.pad), [TestPads.dualSense])

        store.setControllerKey(Wheel.ps2, for: .game(id: game.id, consoleKey: "ps2"), player: 1)
        let driving = PadLaunchLayoutsImpl(store: store, finder: FakeFinder(pads: [TestPads.g29, TestPads.dualSense]))
        let player = driving.players(for: game, emulator: .pcsx2, executable: "/p").first
        XCTAssertEqual(player?.pad, TestPads.g29)
        XCTAssertEqual(player?.inputs(for: "pedal_brake"), [.joystick(.axis(3, .fullInverted))])

        // Choosing a gamepad again lets go of the wheel.
        store.setPad(TestPads.dualSense.reference, forPlayer: 1, playing: Wheel.ps2)
        XCTAssertEqual(store.pad(forPlayer: 1, playing: Wheel.ps2)?.family, .dualSense)
        XCTAssertFalse(PadEmulator.rpcs3.takes(TestPads.g29.reference, asController: "ps3"))
        XCTAssertTrue(PadEmulator.rpcs3.takes(TestPads.g29.reference, asController: Wheel.ps3))
    }

    // MARK: The pane

    private final class FakePadMonitor: PadPressMonitor {
        var onChange: ((PadState) -> Void)?
        func start() {}
        func stop() {}
    }

    private func makePane(_ key: String, store: PadLayoutStore, monitor: PadPressMonitor) throws -> ControlsPaneController {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WheelTests"))
        defaults.removePersistentDomain(forName: "WheelTests")
        let pane = ControlsPaneController(
            subjects: [.init(scope: .console(key: key), title: "T", playerCount: 2, listPads: { [] }, takes: { _, _ in true })],
            store: store, services: .fake(monitor: monitor, defaults: defaults)
        )
        _ = pane.view
        return pane
    }

    func testOneTurnSetsBothWaysAndMovesOn() throws {
        let store = PadLayoutStore(paths: paths, fs: FakeFS()), monitor = FakePadMonitor()
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        let pane = try makePane("arcade", store: store, monitor: monitor)
        pane.chooseController(Wheel.arcade)
        pane.continueCheckbox.performClick(nil)
        pane.select(try XCTUnwrap(pane.editor?.inputs.first { $0.id == "steering.left" }))
        monitor.onChange?(PadState(pressed: [.dualSense: [.rightStickLeft]]))
        let bindings = store.bindings(for: .console(key: Wheel.arcade), player: 1, family: .dualSense)
        XCTAssertEqual(bindings["steering.left"], [.rightStickLeft])
        XCTAssertEqual(bindings["steering.right"], [.rightStickRight])
        XCTAssertEqual(pane.selectedInput?.id, "pedal_gas")
        monitor.onChange?(PadState())
        monitor.onChange?(PadState(pressed: [.dualSense: [.leftTrigger]]))
        XCTAssertEqual(store.bindings(for: .console(key: Wheel.arcade), player: 1, family: .dualSense)["pedal_gas"], [.leftTrigger])
    }

    func testARealWheelIsCaptured() throws {
        let store = PadLayoutStore(paths: paths, fs: FakeFS())
        let pane = try makePane("ps2", store: store, monitor: FakePadMonitor())
        pane.show(connected: [TestPads.g29.reference])
        pane.chooseController(Wheel.ps2)
        func move(steering: Int = 0, brake: Int = 32767) {
            pane.joysticksChanged([JoystickReading(
                vendorID: 0x046D, productID: 0xC24F,
                axes: [.init(rest: 0, value: steering), nil, nil, .init(rest: 32767, value: brake)], buttons: [], hats: []
            )])
        }
        pane.choose(TestPads.g29.reference)
        XCTAssertNil(store.pad(forPlayer: 1), "the wheel is not the player's gamepad")
        pane.continueCheckbox.performClick(nil)
        pane.select(try XCTUnwrap(pane.editor?.inputs.first { $0.id == "steering.left" }))
        move(steering: 12000)
        let kind = TestPads.g29.reference.kind
        var bindings = store.bindings(for: .console(key: Wheel.ps2), player: 1, kind: kind)
        XCTAssertEqual(bindings["steering.left"], [.joystick(.axis(0, .positiveHalf))])
        XCTAssertEqual(bindings["steering.right"], [.joystick(.axis(0, .negativeHalf))])
        XCTAssertEqual(pane.selectedInput?.id, "dpad_up", "past both ways")
        move()
        pane.select(try XCTUnwrap(pane.editor?.inputs.first { $0.id == "pedal_gas" }))
        move(brake: -30000)
        bindings = store.bindings(for: .console(key: Wheel.ps2), player: 1, kind: kind)
        XCTAssertEqual(bindings["pedal_gas"], [.joystick(.axis(3, .fullInverted))])
        XCTAssertEqual(bindings["pedal_brake"], [], "one pedal works one input")
    }
}

// MARK: - Emulators

@MainActor
final class WheelConfigTests: XCTestCase {
    private func values(_ key: String, in section: String, of text: String) -> [String] {
        (INISectionEditor.body(ofSection: section, in: text) ?? [])
            .filter { $0.hasPrefix("\(key) = ") }.map { String($0.dropFirst(key.count + 3)) }
    }

    // MARK: DuckStation

    func testDuckStationNeGcon() {
        let pad = DuckStationPadConfig.deviceName(TestPads.dualSense)
        let text = DuckStationPadConfig.sections(
            players: [TestPads.driver(1, TestPads.dualSense, Wheel.neGcon)],
            globalSettings: "[Pad1]\nType = AnalogController\nCross = SDL-0/A\nLargeMotor = SDL-0/LargeMotor\n"
        ).joined(separator: "\n\n")
        XCTAssertEqual(values("Type", in: "Pad1", of: text), ["NeGcon"])
        XCTAssertEqual(values("SteeringLeft", in: "Pad1", of: text), ["\(pad)/-LeftX"])
        XCTAssertEqual(values("SteeringRight", in: "Pad1", of: text), ["\(pad)/+LeftX"])
        XCTAssertEqual(values("I", in: "Pad1", of: text), ["\(pad)/+RightTrigger", "\(pad)/A"])
        XCTAssertEqual(values("II", in: "Pad1", of: text), ["\(pad)/+LeftTrigger", "\(pad)/X"])
        XCTAssertEqual(values("Cross", in: "Pad1", of: text), [])
        let wheel = DuckStationPadConfig.sections(
            players: [TestPads.driver(1, TestPads.g29, Wheel.neGcon)], globalSettings: ""
        ).joined(separator: "\n\n")
        let device = "SDL-\(TestPads.g29.guid)"
        XCTAssertEqual(values("SteeringLeft", in: "Pad1", of: wheel), ["\(device)/-Axis0"])
        XCTAssertEqual(values("I", in: "Pad1", of: wheel), ["\(device)/FullAxis2~", "\(device)/Button0"])
        XCTAssertEqual(values("Up", in: "Pad1", of: wheel), ["\(device)/Hat0North"])
    }

    // MARK: PCSX2

    private let ps2Settings = """
    [Pad1]
    Type = DualShock2
    Cross = SDL-0/FaceSouth
    [USB1]
    Type = guncon2
    guncon2_Trigger = SDL-8/FaceSouth
    [USB2]
    Type = guncon2
    guncon2_Trigger = SDL-9/FaceSouth
    """

    func testPCSX2WheelTakesOnlyItsPlayersPort() {
        let profile = PCSX2PadConfigWriter.profile(
            players: [TestPads.driver(1, TestPads.dualSense, Wheel.ps2)], globalSettings: ps2Settings
        )
        XCTAssertEqual(values("Type", in: "USB1", of: profile), ["Pad"])
        XCTAssertEqual(values("Pad_subtype", in: "USB1", of: profile), ["0"])
        XCTAssertEqual(values("Pad_SteeringLeft", in: "USB1", of: profile), ["SDL-0/-LeftX"])
        XCTAssertEqual(values("Pad_Throttle", in: "USB1", of: profile), ["SDL-0/+RightTrigger"])
        XCTAssertEqual(values("Pad_L2", in: "USB1", of: profile), ["SDL-0/-RightX"])
        XCTAssertEqual(values("guncon2_Trigger", in: "USB1", of: profile), [])
        XCTAssertEqual(values("guncon2_Trigger", in: "USB2", of: profile), ["SDL-9/FaceSouth"], "the other gun stays")
        XCTAssertEqual(values("Cross", in: "Pad1", of: profile), [], "the pad must not press both")
        let pro = PCSX2PadConfigWriter.profile(
            players: [TestPads.driver(2, TestPads.g29, index: 0, Wheel.ps2Pro)], globalSettings: ps2Settings
        )
        XCTAssertEqual(values("Pad_subtype", in: "USB2", of: pro), ["1"])
        XCTAssertEqual(values("Pad_SteeringRight", in: "USB2", of: pro), ["SDL-0/+JoyAxis0"])
        XCTAssertEqual(values("Pad_Brake", in: "USB2", of: pro), ["SDL-0/FullJoyAxis3~"])
        XCTAssertEqual(values("Pad_L3", in: "USB2", of: pro), ["SDL-0/JoyButton11"])
        XCTAssertEqual(values("Pad_DPadUp", in: "USB2", of: pro), ["SDL-0/Hat0North"])
        XCTAssertEqual(values("Cross", in: "Pad1", of: pro), ["SDL-0/FaceSouth"])
    }

    func testPCSX2LightGunGamesKeepTheirGuns() {
        let players = [TestPads.driver(1, TestPads.dualSense, Wheel.ps2), TestPads.driver(2, TestPads.dualShock4, "ps2")]
        let gunGame = TestPads.game(emulator: BackendID.pcsx2, console: "ps2", isLightGun: true)
        XCTAssertEqual(PCSX2Wheel.players(players, for: gunGame).map(\.player), [2])
        XCTAssertEqual(PCSX2Wheel.players(players, for: TestPads.game(emulator: BackendID.pcsx2, console: "ps2")).count, 2)
    }

    func testPCSX2NumbersARealWheelFirst() {
        let order = PCSX2PadOrder(players: [
            TestPads.driver(1, TestPads.dualShock4, index: 0, "ps2"), TestPads.driver(2, TestPads.g29, index: 1, Wheel.ps2),
        ])
        XCTAssertEqual(order.players.map(\.index), [1, 0])
        XCTAssertEqual(order.hints, ["SDL_JOYSTICK_HIDAPI_PS4": "0", "SDL_JOYSTICK_HIDAPI_PS5": "0"])
    }

    // MARK: RPCS3

    private let ps3File = "/rpcs3/LogitechG27.yml"
    private let ps3Users = "steering:\n  device_type_id: 0\n  type: axis\n  id: 3\n  hat: \"\"\n  reverse: true\nenabled: false\n"

    private func makeWriter(_ fs: FakeFS) -> RPCS3WheelConfigWriter {
        RPCS3WheelConfigWriter(dataDirectory: RPCS3DataDirectory(
            root: URL(fileURLWithPath: "/rpcs3"), logFile: URL(fileURLWithPath: "/rpcs3/RPCS3.log")
        ), fileSystem: fs)
    }

    private func entry(_ key: String, of text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "\(key):") else { return [] }
        return lines[(start + 1)...].prefix { $0.hasPrefix("  ") }.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func testRPCS3WheelIsPluggedInForOneLaunch() throws {
        let fs = FakeFS()
        fs.write(ps3File, ps3Users)
        let writer = makeWriter(fs)
        let driver = TestPads.driver(1, TestPads.numberedDualShock4, Wheel.ps3)
        let other = TestPads.driver(2, TestPads.dualSense, "ps3")
        let ports = writer.prepareForLaunch(players: [driver, other])
        XCTAssertEqual(ports.map(\.player), [1, 2])
        XCTAssertTrue(ports[0].bindings.isEmpty, "the pad must not press both")
        XCTAssertEqual(ports[1], other)

        let text = try XCTUnwrap(fs.string(atPath: ps3File))
        let id = 0x05C4 | 0x054C << 16 | UInt64(6) << 32 | UInt64(16) << 52
        XCTAssertEqual(entry("steering", of: text), [
            "device_type_id: \(id)", "type: axis", "id: 0", "hat: \"\"", "reverse: false",
        ])
        XCTAssertEqual(entry("throttle", of: text).suffix(4), ["type: axis", "id: 5", "hat: \"\"", "reverse: true"])
        XCTAssertEqual(entry("up", of: text)[1...2], ["type: button", "id: 11"])
        // Unbound: released, not pressed.
        XCTAssertEqual(entry("clutch", of: text), ["device_type_id: 0", "type: axis", "id: 0", "hat: \"\"", "reverse: true"])
        XCTAssertTrue(text.contains("enabled: true"))

        // A second launch without a restore in between keeps the original.
        _ = writer.prepareForLaunch(players: [driver])
        writer.restore()
        XCTAssertEqual(fs.string(atPath: ps3File), ps3Users)
        XCTAssertFalse(fs.fileExists(atPath: writer.backupURL.path))
    }

    func testRPCS3RestoresAMissingFileAndLeavesOthersAlone() {
        let fs = FakeFS()
        let writer = makeWriter(fs)
        let plain = [TestPads.driver(1, TestPads.dualSense, "ps3")]
        XCTAssertEqual(writer.prepareForLaunch(players: plain), plain)
        XCTAssertFalse(fs.fileExists(atPath: ps3File))
        _ = writer.prepareForLaunch(players: [TestPads.driver(1, TestPads.numberedDualShock4, Wheel.ps3)])
        XCTAssertTrue(fs.fileExists(atPath: ps3File))
        // OmniEmu quit during the game: the next launch cleans up.
        XCTAssertEqual(writer.prepareForLaunch(players: plain), plain)
        XCTAssertFalse(fs.fileExists(atPath: ps3File))
        // Steering RPCS3 cannot take leaves the player to its own settings.
        let buttons = TestPads.driver(
            1, TestPads.numberedDualShock4, Wheel.ps3, changes: ["steering.left": [.dpadLeft], "steering.right": [.dpadRight]]
        )
        XCTAssertEqual(writer.prepareForLaunch(players: [buttons]), [])
        XCTAssertFalse(fs.fileExists(atPath: ps3File))
    }

    func testRPCS3TakesARealWheel() throws {
        let fs = FakeFS()
        let ports = makeWriter(fs).prepareForLaunch(players: [TestPads.driver(1, TestPads.g29, Wheel.ps3)])
        XCTAssertEqual(ports, [], "their usual port is not touched")
        let text = try XCTUnwrap(fs.string(atPath: ps3File))
        let id = 0xC24F | 0x046D << 16 | UInt64(4) << 32 | UInt64(1) << 42 | UInt64(25) << 52
        XCTAssertEqual(entry("steering", of: text).first, "device_type_id: \(id)")
        XCTAssertEqual(entry("brake", of: text)[1...], ["type: axis", "id: 3", "hat: \"\"", "reverse: false"])
        XCTAssertEqual(entry("left", of: text)[1...3], ["type: hat", "id: 0", "hat: left"])
        XCTAssertEqual(entry("shifter_r", of: text)[1...2], ["type: button", "id: 18"])
    }

    // MARK: MAME

    private func rows(_ type: String, _ sequence: String = "standard", of text: String) -> [String] {
        text.components(separatedBy: "<port type=\"\(type)\">").dropFirst().compactMap { port in
            port.components(separatedBy: "</port>")[0]
                .components(separatedBy: "<newseq type=\"\(sequence)\">").dropFirst().first?
                .components(separatedBy: "</newseq>").first?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func mame(_ players: [PlayerPad], ports: MAMEPortOverrides = MAMEPortOverrides()) -> String {
        MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(), games: [:], globalPorts: ports, pads: MAMEPadPorts(players: players)
        )
    }

    func testMAMEWheelFollowsAGamepad() {
        let text = mame([TestPads.driver(1, TestPads.dualSense, Wheel.arcade)])
        for port in ["P1_PADDLE", "P1_DIAL", "P1_POSITIONAL", "P1_AD_STICK_X"] {
            XCTAssertEqual(rows(port, of: text), ["JOYCODE_1_XAXIS OR MOUSECODE_1_XAXIS"], port)
            XCTAssertEqual(rows(port, "increment", of: text), [], "MAME's own keys stay")
        }
        XCTAssertEqual(rows("P1_PEDAL", of: text), ["JOYCODE_1_SLIDER2_NEG"])
        XCTAssertEqual(rows("P1_PEDAL2", of: text), ["JOYCODE_1_SLIDER1_NEG"])
        XCTAssertEqual(rows("P1_BUTTON7", of: text), ["JOYCODE_1_ZAXIS_NEG_SWITCH"])
        XCTAssertNotNil(try? XMLDocument(xmlString: text))
        XCTAssertEqual(MAMEPadPorts(players: [TestPads.driver(1, TestPads.dualSense, Wheel.arcade)]).launchArguments, [])
    }

    func testMAMEWheelTakesButtonsAndTheOtherWayRound() {
        let text = mame([TestPads.driver(2, TestPads.dualSense, Wheel.arcade, changes: [
            "steering.left": [.rightStickRight, .dpadLeft], "steering.right": [.rightStickLeft, .dpadRight],
            "pedal_gas": [.south, .rightStickUp],
        ])])
        XCTAssertEqual(rows("P2_PADDLE", of: text), ["JOYCODE_2_ZAXIS_REVERSE OR MOUSECODE_2_XAXIS"])
        XCTAssertEqual(rows("P2_PADDLE", "decrement", of: text), ["JOYCODE_2_HAT1LEFT OR KEYCODE_D"])
        XCTAssertEqual(rows("P2_PADDLE", "increment", of: text), ["JOYCODE_2_HAT1RIGHT OR KEYCODE_G"])
        XCTAssertEqual(rows("P2_PEDAL", of: text), ["JOYCODE_2_RZAXIS_NEG"])
        XCTAssertEqual(rows("P2_PEDAL", "increment", of: text), ["JOYCODE_2_BUTTON1 OR KEYCODE_A"])
    }

    func testMAMETakesARealWheelWithoutPlay() {
        let player = TestPads.driver(1, TestPads.g29, Wheel.arcadeClutch)
        let text = mame([player])
        XCTAssertEqual(rows("P1_PADDLE", of: text), ["JOYCODE_1_XAXIS OR MOUSECODE_1_XAXIS"])
        XCTAssertEqual(rows("P1_PEDAL", of: text), ["JOYCODE_1_ZAXIS_REVERSE"])
        XCTAssertEqual(rows("P1_PEDAL2", of: text), ["JOYCODE_1_RXAXIS_REVERSE"])
        XCTAssertEqual(rows("P1_PEDAL3", of: text), ["JOYCODE_1_YAXIS_REVERSE"])
        XCTAssertTrue(rows("P1_BUTTON1", of: text)[0].hasPrefix("JOYCODE_1_BUTTON1"))
        XCTAssertTrue(text.contains("<mapdevice device=\"\(TestPads.g29.guid)\" controller=\"JOYCODE_1\" />"))
        XCTAssertEqual(
            MAMEPadPorts(players: [player]).launchArguments,
            ["-joystick_deadzone", "0", "-joystick_saturation", "1"]
        )
        XCTAssertEqual(MAMEPadCode.code(for: .joystick(.button(40)), joystick: 1), "JOYCODE_1_ADDSW9")
        XCTAssertEqual(MAMEPadCode.code(for: .joystick(.axis(9, .positiveHalf)), joystick: 1), "JOYCODE_1_ADDAXIS2_POS_SWITCH")
    }

    func testMAMEPortOverridesBeatTheWheel() {
        let text = mame(
            [TestPads.driver(1, TestPads.dualSense, Wheel.arcade)], ports: MAMEPortOverrides(["P1_PEDAL": "KEYCODE_Z"])
        )
        XCTAssertEqual(rows("P1_PEDAL", of: text), ["KEYCODE_Z"])
        XCTAssertEqual(rows("P1_PEDAL2", of: text), ["JOYCODE_1_SLIDER1_NEG"])
    }
}
