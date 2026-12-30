import PlayerControl
import XCTest
@testable import OmniEmu

private typealias Panel = ConsoleControllerCatalog

/// Which controller an arcade game starts with.
final class ArcadeControllerAdviceTests: XCTestCase {
    private func game(
        _ set: String, _ controls: [String], buttons: Int = 2, cloneOf: String? = nil, isLightGun: Bool = false,
        console: String = "arcade", override: Set<ControllerKind>? = nil
    ) -> GameDefinition {
        GameDefinition(
            shortName: set, title: set, year: nil, publisher: nil, systemKey: "libretro:\(console)", systemTitle: "Arcade",
            emulatorID: BackendID.libretro, mediaURL: URL(fileURLWithPath: "/\(set).zip"), consoleKey: console,
            isLightGun: isLightGun, cloneOf: cloneOf, controls: controls, buttons: buttons, controllerKindsOverride: override
        )
    }

    /// The control types are the ones MAME gives for these sets.
    func testCabinets() {
        let cabinets: [(GameDefinition, String?)] = [
            (game("outr2", ["joy8way"], buttons: 6), Panel.arcadeWheelKey),
            (game("outrun", ["paddle", "pedal"], buttons: 1), Panel.arcadeWheelKey),
            (game("roadblst", ["pedal", "stick"], buttons: 3), Panel.arcadeWheelKey),
            (game("harddriv", ["paddle", "pedal", "stick"], buttons: 0), Panel.arcadeClutchWheelKey),
            (game("hangon", ["paddle", "pedal"], buttons: 0), Panel.arcadeHandlebarsKey),
            (game("hangon1", ["paddle", "pedal"], buttons: 0, cloneOf: "hangon"), Panel.arcadeHandlebarsKey),
            (game("starwars", ["stick"], buttons: 4), Panel.arcadeYokeKey),
            (game("aburner2", ["stick"]), Panel.arcadeFlightStickKey),
            (game("robotron", ["doublejoy8way"], buttons: 0), Panel.arcadeTwinSticksKey),
            (game("bzone", ["doublejoy"], buttons: 1), Panel.arcadeTwinSticksKey),
            (game("centiped", ["joy8way", "trackball"], buttons: 1), Panel.arcadeTrackballKey),
            (game("arkanoid", ["dial"], buttons: 1), Panel.arcadeSpinnerKey),
            (game("ddr2m", ["joy"], buttons: 6), Panel.arcadeDanceStageKey),
            (game("ddragon", ["joy8way"], buttons: 3), nil),
            (game("sf2ce", ["joy8way"], buttons: 6), nil),
            (game("timecrs2", ["lightgun", "pedal"], isLightGun: true), nil),
            (game("outrun", ["pedal"], console: "genesis"), nil),
        ]
        for (game, key) in cabinets {
            XCTAssertEqual(ArcadeControllerAdvice.controllerKey(for: game), key, game.shortName)
        }
    }

    /// No panel is suggested that lacks buttons the game has.
    func testAGameWithMoreButtonsKeepsTheJoystick() {
        XCTAssertNil(ArcadeControllerAdvice.controllerKey(for: game("x", ["stick"], buttons: 7)))
    }

    func testTheUsersOwnControllersComeFirst() {
        XCTAssertEqual(
            ArcadeControllerAdvice.controllerKey(for: game("sf2ce", ["joy8way"], override: [.wheel])), Panel.arcadeWheelKey
        )
        XCTAssertNil(ArcadeControllerAdvice.controllerKey(for: game("outrun", ["pedal"], override: [.joystick])))
    }

    @MainActor
    func testWhatThePlayerChoseComesBeforeTheCabinet() {
        let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/support"), cacheDirectory: URL(fileURLWithPath: "/cache"))
        let store = PadLayoutStore(paths: paths, fs: FakeFS())
        let scope = game("outr2", ["joy8way"], buttons: 6).padLayoutScope
        XCTAssertEqual(store.controllerKey(for: scope, player: 1), Panel.arcadeWheelKey)
        XCTAssertFalse(store.hasChanges(for: scope))
        store.setControllerKey(Panel.arcadeSpinnerKey, for: .console(key: "arcade"), player: 1)
        XCTAssertEqual(store.controllerKey(for: scope, player: 1), Panel.arcadeSpinnerKey)
        store.setControllerKey("arcade", for: scope, player: 1)
        XCTAssertEqual(store.controllerKey(for: scope, player: 1), "arcade")
        XCTAssertEqual(store.controllerKey(for: scope, player: 2), Panel.arcadeWheelKey)
    }

    @MainActor
    func testTheJoystickCanBeChosenForAGameMadeForAWheel() {
        let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/support"), cacheDirectory: URL(fileURLWithPath: "/cache"))
        let fs = FakeFS(), scope = game("outr2", ["joy8way"], buttons: 6).padLayoutScope
        let store = PadLayoutStore(paths: paths, fs: fs)
        store.setControllerKey("arcade", for: scope, player: 1)
        XCTAssertEqual(PadLayoutStore(paths: paths, fs: fs).controllerKey(for: scope, player: 1), "arcade")
        // For the whole system the joystick is no choice, but what games get
        // that were made for nothing else.
        store.setControllerKey("arcade", for: .console(key: "arcade"), player: 2)
        XCTAssertEqual(store.controllerKey(for: scope, player: 2), Panel.arcadeWheelKey)
    }
}

/// The panels in the built-in player.
final class LibretroArcadePadTests: XCTestCase {
    private func layout(_ key: String, core: LibretroCoreID? = nil, kind: PadKind = .gamepad(.dualSense)) throws -> PlayerInputLayout {
        let pad = kind == .keyboard ? ConnectedPad.keyboard : TestPads.dualSense
        let player = PlayerPad(
            player: 1, controllerKey: key, pad: pad, index: 0, nameOrdinal: 1,
            bindings: ConsoleInputCatalog.defaultBindings(forConsoleKey: key, kind: kind)
        )
        return try XCTUnwrap(LibretroPadLayouts.arguments(for: [player], core: core).last.flatMap { PlayerInputLayout($0) })
    }

    private func bound(_ pad: RetroPad, in layout: PlayerInputLayout) -> Bool {
        layout.sources[pad.rawValue]?.isEmpty == false
    }

    func testTheWheelHasGasAndBrakeOnPadAndKeys() throws {
        for kind in [PadKind.gamepad(.dualSense), .keyboard] {
            let wheel = try layout(Panel.arcadeWheelKey, core: .xemuChihiro, kind: kind)
            for control in [RetroPad.r2, .l2, .leftStickLeft, .leftStickRight, .l, .r, .y, .start, .select] {
                XCTAssertTrue(bound(control, in: wheel), "\(kind) \(control)")
            }
        }
    }

    /// They open OutRun 2's service menu in the middle of a race.
    func testNoButtonIsAnOperatorsSwitch() throws {
        let linked = try layout(Panel.arcadeWheelKey, core: .xemuChihiro)
        XCTAssertFalse(bound(.l3, in: linked))
        XCTAssertFalse(bound(.r3, in: linked))
        XCTAssertTrue(bound(.l3, in: try layout(Panel.arcadeWheelKey)), "MAME's button 7")
    }

    func testTwinSticksUseBothSticks() throws {
        let sticks = try layout(Panel.arcadeTwinSticksKey)
        XCTAssertTrue(bound(.leftStickUp, in: sticks))
        XCTAssertTrue(bound(.rightStickLeft, in: sticks))
    }
}

/// The panels in MAME itself.
@MainActor
final class ArcadePanelPortTests: XCTestCase {
    private func ports(_ key: String) -> MAMEPadPorts {
        MAMEPadPorts(players: [PlayerPad(
            player: 1, controllerKey: key, pad: TestPads.dualSense, index: 0, nameOrdinal: 1,
            bindings: ConsoleInputCatalog.defaultBindings(forConsoleKey: key, kind: .gamepad(.dualSense))
        )])
    }

    /// Every input works something in the games made for the panel.
    func testPortsOfEveryPanel() {
        let analog: [String: [String]] = [
            Panel.arcadeWheelKey: ["PADDLE", "DIAL", "POSITIONAL", "AD_STICK_X", "PEDAL", "PEDAL2"],
            Panel.arcadeHandlebarsKey: ["PADDLE", "DIAL", "POSITIONAL", "AD_STICK_X", "AD_STICK_Y", "PEDAL", "PEDAL2"],
            Panel.arcadeFlightStickKey: ["AD_STICK_X", "AD_STICK_Y", "AD_STICK_Z", "PEDAL"],
            Panel.arcadeYokeKey: ["AD_STICK_X", "AD_STICK_Y"],
            Panel.arcadeTwinSticksKey: [], Panel.arcadeDanceStageKey: [],
        ]
        for (key, expected) in analog {
            XCTAssertEqual(ports(key).analogRows.map(\.port), expected.map { "P1_\($0)" }, key)
        }
        XCTAssertTrue(Set(ports(Panel.arcadeTwinSticksKey).portTypes).isSuperset(of: [
            "P1_JOYSTICKLEFT_UP", "P1_JOYSTICKLEFT_RIGHT", "P1_JOYSTICKRIGHT_DOWN", "P1_JOYSTICKRIGHT_LEFT", "P1_BUTTON4",
        ]))
        XCTAssertTrue(Set(ports(Panel.arcadeDanceStageKey).portTypes).isSuperset(of: ["P1_JOYSTICK_UP", "P1_JOYSTICK_LEFT"]))
    }

    func testEveryPanelInputIsRead() {
        for key in Panel.controllerKeys(forConsoleKey: "arcade") {
            XCTAssertTrue(PadEmulator.mame.joystickControllerKeys.contains(key), key)
            let inputs = Set(ConsoleInputCatalog.inputs(forConsoleKey: key).map(\.id))
            let panel = MAMEPanel.panel(forController: key)
            let numbered = Set((1...panel.buttonCount).map { "button_\($0)" })
            XCTAssertEqual(inputs.filter { $0.range(of: #"^button_\d+$"#, options: .regularExpression) != nil }, numbered, key)
        }
    }
}
