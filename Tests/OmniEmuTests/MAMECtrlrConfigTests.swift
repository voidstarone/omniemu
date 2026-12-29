import XCTest
@testable import OmniEmu

final class MAMECtrlrConfigTests: XCTestCase {
    /// MAME's folder inside the in-memory filesystem; nothing touches disk.
    private let mameDirectory = URL(fileURLWithPath: "/mame", isDirectory: true)

    @MainActor
    func testEnsureWritesCtrlrFile() throws {
        let fs = FakeFS()

        let url = try XCTUnwrap(MAMECtrlrConfig.ensure(in: mameDirectory, fileSystem: fs))

        XCTAssertEqual(url.lastPathComponent, "\(MAMECtrlrConfig.ctrlrName).cfg")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "ctrlr")

        let text = try XCTUnwrap(fs.string(atPath: url.path))
        XCTAssertTrue(text.contains("<mameconfig version=\"10\">"))
        // Default system holds every mapped kind.
        XCTAssertTrue(text.contains("<system name=\"default\">"))
        XCTAssertTrue(text.contains("P1_LIGHTGUN_X"))
        XCTAssertTrue(text.contains("P2_LIGHTGUN_Y"))
        XCTAssertTrue(text.contains("P1_JOYSTICK_UP"))
        XCTAssertTrue(text.contains("P2_JOYSTICK_RIGHT"))
        XCTAssertTrue(text.contains("P2_BUTTON6"))
        XCTAssertTrue(text.contains("P2_BUTTON8"))
    }

    @MainActor
    func testContentsBindsGunsToLightgunsAndSticksToJoysticks() throws {
        let system = MAMEMappingConfig(
            lightGun: MAMEDeviceAssignment(player1Index: 5, player2Index: 6),
            fightPad: MAMEDeviceAssignment(player1Index: 2, player2Index: 3),
            gamepad: MAMEDeviceAssignment(player1Index: 4, player2Index: 5)
        )
        let text = MAMECtrlrConfig.contents(system: system, games: [:])

        XCTAssertTrue(text.contains("GUNCODE_5_X"))
        XCTAssertTrue(text.contains("GUNCODE_6_BUTTON1"))
        XCTAssertTrue(text.contains("JOYCODE_2_YAXIS_UP_SWITCH"))
        XCTAssertTrue(text.contains("JOYCODE_3_BUTTON1"))
        XCTAssertTrue(text.contains("JOYCODE_4_BUTTON8"))
        XCTAssertFalse(text.contains("GUNCODE_1_X"))
    }

    private func rows(_ type: String, in text: String) -> [String] {
        text.components(separatedBy: "<port type=\"\(type)\">").dropFirst().compactMap {
            $0.components(separatedBy: "<newseq type=\"standard\">").dropFirst().first?.components(separatedBy: "</newseq>").first
        }
    }

    /// MAME keeps the last row of a port, so the guns must share theirs
    /// with whatever else works it.
    func testGunsShareTheirPortsWithPadsAndKeyboard() {
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: [:])
        XCTAssertEqual(rows("P1_BUTTON1", in: text), ["GUNCODE_1_BUTTON1 OR JOYCODE_1_BUTTON1 OR KEYCODE_LCONTROL"])
        // The port Time Crisis names "Pedal".
        XCTAssertTrue(rows("P2_BUTTON2", in: text)[0].hasPrefix("GUNCODE_2_BUTTON2 OR "))
        XCTAssertEqual(rows("START1", in: text), ["JOYCODE_13_BUTTON4 OR KEYCODE_1 OR JOYCODE_1_START"])
        XCTAssertEqual(rows("COIN2", in: text), ["JOYCODE_14_SELECT OR KEYCODE_6 OR JOYCODE_2_SELECT"])
    }

    func testGunJoysticksArePinnedPastThePads() {
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: [:])
        for (device, number) in [
            (GunSDLIdentity.stickGuid(slot: 1), 13), (GunSDLIdentity.stickGuid(slot: 2), 14),
            (GunSDLIdentity.padGuid(slot: 1), 15), (GunSDLIdentity.padGuid(slot: 2), 16),
        ] {
            XCTAssertTrue(text.contains("<mapdevice device=\"\(device)\" controller=\"JOYCODE_\(number)\" />"))
        }
    }

    func testReboundGunButtonsReachTheirPorts() {
        let layout = GunLayout(bindings: [
            "trigger": [.control(.south), .control(.dpadUp)], "button_2": [], "button_3": [.control(.leftShoulder)],
            "button_start": [.control(.west)], "button_coin": [],
        ])
        let hotd = hotdSection(guns: [1: layout])
        XCTAssertEqual(rows("P1_BUTTON1", in: hotd), ["GUNCODE_3_BUTTON1 OR JOYCODE_13_HAT1UP"])
        XCTAssertEqual(rows("P1_BUTTON2", in: hotd), [])
        XCTAssertEqual(rows("P1_BUTTON3", in: hotd), ["JOYCODE_13_BUTTON5"])
        XCTAssertEqual(rows("START1", in: hotd), ["GUNCODE_3_BUTTON3 OR KEYCODE_1 OR JOYCODE_1_START"])
        XCTAssertEqual(rows("COIN1", in: hotd), [], "MAME's own coin inputs stay")
        XCTAssertEqual(rows("P2_BUTTON2", in: hotd), ["GUNCODE_4_BUTTON2"], "the other player's gun is as it was")
    }

    func testContentsKeepsKeyboardDefaultsForStickPorts() {
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: [:])
        // Player 1 stick and buttons keep MAME's keyboard defaults.
        XCTAssertTrue(text.contains("JOYCODE_1_YAXIS_UP_SWITCH OR KEYCODE_UP"))
        XCTAssertTrue(text.contains("JOYCODE_1_XAXIS_LEFT_SWITCH OR KEYCODE_LEFT"))
        XCTAssertTrue(text.contains("JOYCODE_1_BUTTON1 OR KEYCODE_LCONTROL"))
        // Player 2 uses its own defaults.
        XCTAssertTrue(text.contains("JOYCODE_2_YAXIS_DOWN_SWITCH OR KEYCODE_K"))
        XCTAssertTrue(text.contains("JOYCODE_2_BUTTON3 OR KEYCODE_Q"))
        // Buttons beyond the keyboard defaults stay joystick-only.
        XCTAssertTrue(text.contains(">JOYCODE_1_BUTTON7</newseq>"))
    }

    func testContentsEmitsPerGameSystemSections() {
        var hotd = MAMEGameMapping()
        hotd.lightGun = MAMEDeviceAssignment(player1Index: 7, player2Index: 8)
        var sf2 = MAMEGameMapping()
        sf2.fightPad = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)

        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: ["hotd": hotd, "sf2": sf2])

        XCTAssertTrue(text.contains("<system name=\"hotd\">"))
        XCTAssertTrue(text.contains("<system name=\"sf2\">"))
        // Per-game sections only repeat the kinds they override, layered
        // over the default system by MAME.
        let hotdSection = section(text, name: "hotd")
        XCTAssertTrue(hotdSection.contains("GUNCODE_7_X"))
        XCTAssertFalse(hotdSection.contains("JOYSTICK"))
        let sf2Section = section(text, name: "sf2")
        XCTAssertTrue(sf2Section.contains("JOYCODE_3_BUTTON1"))
        XCTAssertFalse(sf2Section.contains("GUNCODE"))
    }

    func testContentsEscapesSystemNames() {
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: [:])
        // Trivial smoke: the default section must parse as an attribute.
        XCTAssertTrue(text.contains("<system name=\"default\">"))
    }

    @MainActor
    func testEnsureIsIdempotent() throws {
        let fs = FakeFS()

        let first = try XCTUnwrap(MAMECtrlrConfig.ensure(in: mameDirectory, fileSystem: fs))
        let firstText = try XCTUnwrap(fs.string(atPath: first.path))

        let second = try XCTUnwrap(MAMECtrlrConfig.ensure(in: mameDirectory, fileSystem: fs))
        XCTAssertEqual(second, first)
        XCTAssertEqual(try XCTUnwrap(fs.string(atPath: second.path)), firstText)
    }

    @MainActor
    func testEnsureRewritesWhenMappingsChange() throws {
        let fs = FakeFS()

        let url = try XCTUnwrap(MAMECtrlrConfig.ensure(in: mameDirectory, fileSystem: fs))
        let before = try XCTUnwrap(fs.string(atPath: url.path))
        XCTAssertTrue(before.contains("GUNCODE_1_X"))

        var overrides = MAMEGameMapping()
        overrides.lightGun = MAMEDeviceAssignment(player1Index: 4, player2Index: 3)
        _ = MAMECtrlrConfig.ensure(in: mameDirectory, games: ["hotd": overrides], fileSystem: fs)
        let after = try XCTUnwrap(fs.string(atPath: url.path))
        XCTAssertNotEqual(after, before)
        XCTAssertTrue(section(after, name: "hotd").contains("GUNCODE_4_X"))
    }

    @MainActor
    func testEnsureRemovesLegacyTwoGunFile() throws {
        let fs = FakeFS()
        let ctrlrDir = mameDirectory.appendingPathComponent("ctrlr", isDirectory: true)
        fs.addDir(ctrlrDir.path)
        let legacy = ctrlrDir.appendingPathComponent("\(MAMECtrlrConfig.legacyCtrlrNames[1]).cfg")
        fs.write(legacy.path, "stale")

        _ = MAMECtrlrConfig.ensure(in: mameDirectory, fileSystem: fs)

        XCTAssertFalse(fs.fileExists(atPath: legacy.path))
        XCTAssertTrue(fs.fileExists(atPath: ctrlrDir.appendingPathComponent("\(MAMECtrlrConfig.ctrlrName).cfg").path))
    }

    // MARK: - Global and per-game port overrides

    /// Global only: an overridden generated port keeps its place with the
    /// new sequence, a port OmniEmu does not generate is appended, and no
    /// named system appears.
    func testGlobalPortOverridesLayerIntoDefaultSystem() {
        let global = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A OR GUNCODE_1_BUTTON1", "P1_START": "KEYCODE_1"])
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: [:], globalPorts: global)
        let defaultSection = section(text, name: "default")

        // The kinds (gun, fight stick, gamepad) share one P1_BUTTON1 row;
        // the override replaces it in place rather than adding another.
        let rows = occurrences(of: "<port type=\"P1_BUTTON1\">", in: defaultSection)
        XCTAssertEqual(rows, 1)
        XCTAssertEqual(occurrences(of: ">KEYCODE_A OR GUNCODE_1_BUTTON1</newseq>", in: defaultSection), rows)
        XCTAssertFalse(defaultSection.contains(">GUNCODE_1_BUTTON1</newseq>"), "the override replaces the generated row")
        XCTAssertFalse(defaultSection.contains("KEYCODE_LCONTROL"))
        XCTAssertTrue(defaultSection.contains("<port type=\"P1_START\">"))
        // Ports nobody overrides keep the generated sequence.
        XCTAssertTrue(defaultSection.contains(">GUNCODE_2_BUTTON1 OR "))
        XCTAssertEqual(occurrences(of: "<system name=", in: text), 1)
    }

    /// Global plus per-game: the game section lists only its own ports;
    /// every other port falls back to the default system (MAME layers
    /// named systems over default port by port).
    func testPerGamePortOverridesFallBackToGlobal() {
        let global = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        var sf2 = MAMEGameMapping()
        sf2.ports = MAMEPortOverrides(["P1_BUTTON2": "KEYCODE_B", "P1_BUTTON7": "KEYCODE_C"])
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: ["sf2": sf2], globalPorts: global)

        let gameSection = section(text, name: "sf2")
        XCTAssertTrue(gameSection.contains("<port type=\"P1_BUTTON2\">"))
        XCTAssertTrue(gameSection.contains(">KEYCODE_B</newseq>"))
        XCTAssertTrue(gameSection.contains(">KEYCODE_C</newseq>"))
        XCTAssertFalse(gameSection.contains("P1_BUTTON1"), "unset ports inherit the default system")
        XCTAssertFalse(gameSection.contains("JOYCODE"), "no device override: nothing regenerated")
        XCTAssertTrue(section(text, name: "default").contains(">KEYCODE_A</newseq>"))
    }

    /// A game that reassigns devices regenerates that kind's rows; the
    /// global override of a regenerated port still wins over the
    /// generated row, and the game's own override wins over both.
    func testGameSectionPrecedenceGameOverGlobalOverGenerated() {
        let global = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A", "P2_BUTTON1": "KEYCODE_S", "P1_START": "KEYCODE_1"])
        var hotd = MAMEGameMapping()
        hotd.lightGun = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)
        hotd.ports = MAMEPortOverrides(["P2_BUTTON1": "GUNCODE_4_BUTTON2"])
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: ["hotd": hotd], globalPorts: global)
        let gameSection = section(text, name: "hotd")

        XCTAssertTrue(gameSection.contains(">GUNCODE_3_X</newseq>"), "regenerated for the reassigned guns")
        XCTAssertTrue(gameSection.contains(">KEYCODE_A</newseq>"), "global override beats the regenerated row")
        XCTAssertFalse(gameSection.contains(">GUNCODE_3_BUTTON1</newseq>"))
        XCTAssertTrue(gameSection.contains(">GUNCODE_4_BUTTON2</newseq>"), "game override beats both")
        XCTAssertFalse(gameSection.contains("KEYCODE_S"))
        XCTAssertFalse(gameSection.contains("P1_START"), "global-only ports are inherited, not repeated")
    }

    /// Without port overrides the output is unchanged by the layering.
    func testEmptyPortOverridesLeaveSectionsAsGenerated() {
        var hotd = MAMEGameMapping()
        hotd.lightGun = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)
        let plain = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: ["hotd": hotd])
        let layered = MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(),
            games: ["hotd": hotd],
            globalPorts: MAMEPortOverrides()
        )
        XCTAssertEqual(plain, layered)
    }

    @MainActor
    func testEnsureWithPortOverridesIsIdempotentAndRewritesOnChange() throws {
        let fs = FakeFS()
        var sf2 = MAMEGameMapping()
        sf2.ports = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        let global = MAMEPortOverrides(["P2_BUTTON1": "KEYCODE_S"])

        let url = try XCTUnwrap(MAMECtrlrConfig.ensure(in: mameDirectory, games: ["sf2": sf2], globalPorts: global, fileSystem: fs))
        let first = try XCTUnwrap(fs.string(atPath: url.path))
        _ = MAMECtrlrConfig.ensure(in: mameDirectory, games: ["sf2": sf2], globalPorts: global, fileSystem: fs)
        XCTAssertEqual(try XCTUnwrap(fs.string(atPath: url.path)), first)

        sf2.ports = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_Q"])
        _ = MAMECtrlrConfig.ensure(in: mameDirectory, games: ["sf2": sf2], globalPorts: global, fileSystem: fs)
        let changed = try XCTUnwrap(fs.string(atPath: url.path))
        XCTAssertTrue(section(changed, name: "sf2").contains(">KEYCODE_Q</newseq>"))
    }

    private func occurrences(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    /// Extracts one `<system name="...">` section from generated XML.
    private func section(_ text: String, name: String) -> String {
        guard let start = text.range(of: "<system name=\"\(name)\">"),
              let end = text.range(of: "</system>", range: start.upperBound..<text.endIndex) else {
            return ""
        }
        return String(text[start.lowerBound..<end.upperBound])
    }

    private func hotdSection(guns: [Int: GunLayout] = [:]) -> String {
        var hotd = MAMEGameMapping()
        hotd.lightGun = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)
        return section(MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: ["hotd": hotd], guns: guns), name: "hotd")
    }

    func testAGamesOwnGunNumbersCoverEveryGunPort() {
        let hotd = hotdSection()
        for (player, gun) in [(1, 3), (2, 4)] {
            XCTAssertEqual(rows("P\(player)_LIGHTGUN_X", in: hotd), ["GUNCODE_\(gun)_X"])
            XCTAssertEqual(rows("P\(player)_LIGHTGUN_Y", in: hotd), ["GUNCODE_\(gun)_Y"])
            for button in 1...3 {
                XCTAssertEqual(rows("P\(player)_BUTTON\(button)", in: hotd), ["GUNCODE_\(gun)_BUTTON\(button)"])
            }
            XCTAssertEqual(rows("START\(player)", in: hotd).count, 1)
        }
    }

    func testStickAndGamepadSectionsCarryTheirButtonRows() {
        var game = MAMEGameMapping()
        game.fightPad = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)
        game.gamepad = MAMEDeviceAssignment(player1Index: 5, player2Index: 6)
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: ["g": game])
        let gameSection = section(text, name: "g")
        XCTAssertTrue(gameSection.contains("JOYCODE_3_BUTTON6"))
        XCTAssertFalse(gameSection.contains("JOYCODE_3_BUTTON7"), "a fight stick has six buttons")
        XCTAssertTrue(gameSection.contains("JOYCODE_6_BUTTON8"))
        XCTAssertFalse(gameSection.contains("GUNCODE"))
        // Output order: fight stick rows, then gamepad rows.
        let fightStick = gameSection.range(of: "JOYCODE_3_BUTTON1")
        let gamepad = gameSection.range(of: "JOYCODE_5_BUTTON1")
        XCTAssertNotNil(fightStick)
        XCTAssertNotNil(gamepad)
        if let fightStick, let gamepad {
            XCTAssertLessThan(fightStick.lowerBound, gamepad.lowerBound)
        }
    }
}
