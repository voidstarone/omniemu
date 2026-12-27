import XCTest
@testable import mamer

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

    /// Reaper rebindings add port rows while the trigger's BUTTON1 row
    /// always stays. Mouse-button controls drive the GUNCODE device;
    /// key-based controls (reload) have no GUNCODE token and are skipped.
    func testContentsBindsReboundReaperButtonPorts() {
        var bindings = ReaperBindingConfig()
        bindings.controls["sideButton"] = ReaperControlBinding(targets: ["mame": "BUTTON2"])
        bindings.controls["magazineButton"] = ReaperControlBinding(targets: ["mame": "BUTTON3"])
        bindings.controls["reloadButton"] = ReaperControlBinding(targets: ["mame": "START"])
        let text = MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(),
            games: [:],
            reaperBindings: bindings
        )
        XCTAssertTrue(text.contains("P1_BUTTON1"))
        XCTAssertTrue(text.contains("GUNCODE_1_BUTTON2"))
        XCTAssertTrue(text.contains("GUNCODE_2_BUTTON3"))
        // Reload is key-based and no gun stick is pinned: no START row.
        XCTAssertFalse(text.contains("P1_START1"))
    }

    /// A captured mouse button can drive any MAME port: binding the
    /// magazine button (captured as Button 3) to COIN1 emits
    /// P1_COIN1 ← GUNCODE_1_BUTTON3.
    func testContentsBindsGunButtonToCoinAndStart() {
        var bindings = ReaperBindingConfig()
        bindings.controls["magazineButton"] = ReaperControlBinding(
            rawInput: RawGunInput(kind: .button, usage: 3),
            targets: ["mame": "COIN"]
        )
        bindings.controls["sideButton"] = ReaperControlBinding(
            rawInput: RawGunInput(kind: .button, usage: 2),
            targets: ["mame": "START"]
        )
        let text = MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(),
            games: [:],
            reaperBindings: bindings
        )
        XCTAssertTrue(text.contains("<port type=\"P1_COIN1\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">GUNCODE_1_BUTTON3</newseq>"))
        XCTAssertTrue(text.contains("<port type=\"P1_START1\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">GUNCODE_1_BUTTON2</newseq>"))
        XCTAssertTrue(text.contains("<port type=\"P2_START2\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">GUNCODE_2_BUTTON2</newseq>"))
        XCTAssertTrue(text.contains("<port type=\"P2_COIN2\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">GUNCODE_2_BUTTON3</newseq>"))
    }

    /// The pedal works out of the box: with zero rebindings the ctrlr
    /// binds BUTTON2 (the port Time Crisis names "Pedal") to the gun's
    /// second button, plus the trigger on BUTTON1.
    func testContentsBindsPedalByDefault() {
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: [:])
        XCTAssertTrue(text.contains("<port type=\"P1_BUTTON1\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">GUNCODE_1_BUTTON1</newseq>"))
        XCTAssertTrue(text.contains("<port type=\"P1_BUTTON2\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">GUNCODE_1_BUTTON2</newseq>"))
        XCTAssertTrue(text.contains("<port type=\"P2_BUTTON2\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">GUNCODE_2_BUTTON2</newseq>"))
        XCTAssertTrue(text.contains("<port type=\"P1_BUTTON3\">"))
    }

    /// Defaults are not force-binds: explicitly unbinding a control
    /// (empty target) removes its port row, so a game that uses BUTTON2
    /// for something else keeps it free.
    func testContentsRespectsExplicitUnbind() {
        var bindings = ReaperBindingConfig()
        bindings.controls["sideButton"] = ReaperControlBinding(targets: ["mame": ""])
        let text = MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(),
            games: [:],
            reaperBindings: bindings
        )
        // The gun's BUTTON2 sequence must be gone (fight-stick rows may
        // still carry their own JOYCODE BUTTON2 lines).
        XCTAssertFalse(text.contains("GUNCODE_1_BUTTON2"))
        XCTAssertTrue(text.contains("GUNCODE_1_BUTTON1"))
    }

    /// Front barrel (key-based) defaults to START1 through the gun's
    /// virtual stick, but only once Detect pinned the stick JOYCODEs —
    /// without the pinning, no stick sequence is emitted.
    func testFrontBarrelBindsStartThroughGunStick() {
        var mappings = MAMEMappingConfig()
        let textWithoutSticks = MAMECtrlrConfig.contents(
            system: mappings,
            games: [:],
            reaperBindings: ReaperBindingConfig()
        )
        XCTAssertFalse(textWithoutSticks.contains("START1"))

        mappings.gunSticks = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)
        let text = MAMECtrlrConfig.contents(
            system: mappings,
            games: [:],
            reaperBindings: ReaperBindingConfig()
        )
        XCTAssertTrue(text.contains("<port type=\"P1_START1\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">JOYCODE_3_BUTTON4</newseq>"))
        XCTAssertTrue(text.contains("<port type=\"P2_START2\">"))
        XCTAssertTrue(text.contains("<newseq type=\"standard\">JOYCODE_4_BUTTON4</newseq>"))
    }

    /// Targets for other backends never leak into the MAME ctrlr file.
    func testContentsIgnoresOtherBackendTargets() {
        var bindings = ReaperBindingConfig()
        bindings.controls["trigger"] = ReaperControlBinding(
            rawInput: RawGunInput(kind: .button, usage: 1),
            targets: ["mame": "BUTTON1", "pcsx2": "Cross"]
        )
        let text = MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(),
            games: [:],
            reaperBindings: bindings
        )
        XCTAssertTrue(text.contains("GUNCODE_1_BUTTON1"))
        XCTAssertFalse(text.contains("Cross"))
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
        XCTAssertFalse(hotdSection.contains("JOYCODE"))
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
        let legacy = ctrlrDir.appendingPathComponent("\(MAMECtrlrConfig.legacyCtrlrName).cfg")
        fs.write(legacy.path, "stale")

        _ = MAMECtrlrConfig.ensure(in: mameDirectory, fileSystem: fs)

        XCTAssertFalse(fs.fileExists(atPath: legacy.path))
        XCTAssertTrue(fs.fileExists(atPath: ctrlrDir.appendingPathComponent("\(MAMECtrlrConfig.ctrlrName).cfg").path))
    }

    // MARK: - Global and per-game port overrides

    /// Global only: an overridden generated port keeps its place with the
    /// new sequence, a port Mamer does not generate is appended, and no
    /// named system appears.
    func testGlobalPortOverridesLayerIntoDefaultSystem() {
        let global = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A OR GUNCODE_1_BUTTON1", "P1_START": "KEYCODE_1"])
        let text = MAMECtrlrConfig.contents(system: MAMEMappingConfig(), games: [:], globalPorts: global)
        let defaultSection = section(text, name: "default")

        // The default system generates P1_BUTTON1 once per mapped kind
        // (gun, fight stick, gamepad); the override replaces every one in
        // place rather than adding another row.
        let rows = occurrences(of: "<port type=\"P1_BUTTON1\">", in: defaultSection)
        XCTAssertEqual(rows, 3)
        XCTAssertEqual(occurrences(of: ">KEYCODE_A OR GUNCODE_1_BUTTON1</newseq>", in: defaultSection), rows)
        XCTAssertFalse(defaultSection.contains(">GUNCODE_1_BUTTON1</newseq>"), "the override replaces the generated row")
        XCTAssertFalse(defaultSection.contains(">JOYCODE_1_BUTTON1 OR KEYCODE_LCONTROL</newseq>"))
        XCTAssertTrue(defaultSection.contains("<port type=\"P1_START\">"))
        // Ports nobody overrides keep the generated sequence.
        XCTAssertTrue(defaultSection.contains(">GUNCODE_2_BUTTON1</newseq>"))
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

    // MARK: - Whole-section pins (light-gun ports)

    /// Byte-for-byte pins of one per-game light-gun section. Expected text
    /// was derived from the pre-refactor generator, so any change to the
    /// port order, names, sequences or indentation shows here.
    private func hotdSection(
        gunSticks: MAMEDeviceAssignment?,
        bindings: ReaperBindingConfig = ReaperBindingConfig()
    ) -> String {
        var hotd = MAMEGameMapping()
        hotd.lightGun = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)
        let text = MAMECtrlrConfig.contents(
            system: MAMEMappingConfig(gunSticks: gunSticks),
            games: ["hotd": hotd],
            reaperBindings: bindings
        )
        return section(text, name: "hotd")
    }

    func testLightGunSectionWithDefaultBindingsAndPinnedSticks() {
        let hotd = hotdSection(gunSticks: MAMEDeviceAssignment(player1Index: 7, player2Index: 8))
        XCTAssertEqual(hotd, Self.goldenA)
    }

    func testLightGunSectionWithoutPinnedSticksSkipsKeyBasedControls() {
        let hotd = hotdSection(gunSticks: nil)
        XCTAssertEqual(hotd, Self.goldenC)
        XCTAssertFalse(hotd.contains("JOYCODE"))
    }

    func testLightGunSectionWithMixedRebindings() {
        var bindings = ReaperBindingConfig()
        // Unbound: no BUTTON1 from the trigger.
        bindings.controls["trigger"] = ReaperControlBinding(targets: [BackendID.mame: ""])
        // A captured button outside the gun's 1...3 range binds nothing.
        bindings.controls["sideButton"] = ReaperControlBinding(
            rawInput: RawGunInput(kind: .button, usage: 5),
            targets: [BackendID.mame: "BUTTON2"]
        )
        // A captured mouse button replaces the control's own.
        bindings.controls["magazineButton"] = ReaperControlBinding(
            rawInput: RawGunInput(kind: .button, usage: 2),
            targets: [BackendID.mame: "BUTTON1"]
        )
        bindings.controls["auxHoldButton"] = ReaperControlBinding(targets: [BackendID.mame: "COIN"])
        // The slide has neither a mouse button nor a stick button.
        bindings.controls["slide"] = ReaperControlBinding(targets: [BackendID.mame: "SERVICE1"])
        let hotd = hotdSection(gunSticks: MAMEDeviceAssignment(player1Index: 7, player2Index: 8), bindings: bindings)
        XCTAssertEqual(hotd, Self.goldenB)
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

    private static let goldenA = """
        <system name="hotd">
                <input>
                <port type="P1_LIGHTGUN_X">
                            <newseq type="standard">GUNCODE_3_X</newseq>
                        </port>
                <port type="P1_LIGHTGUN_Y">
                            <newseq type="standard">GUNCODE_3_Y</newseq>
                        </port>
                <port type="P1_BUTTON1">
                            <newseq type="standard">GUNCODE_3_BUTTON1</newseq>
                        </port>
                <port type="P1_BUTTON2">
                            <newseq type="standard">GUNCODE_3_BUTTON2</newseq>
                        </port>
                <port type="P1_BUTTON3">
                            <newseq type="standard">GUNCODE_3_BUTTON3</newseq>
                        </port>
                <port type="P1_START1">
                            <newseq type="standard">JOYCODE_7_BUTTON4</newseq>
                        </port>
                <port type="P2_LIGHTGUN_X">
                            <newseq type="standard">GUNCODE_4_X</newseq>
                        </port>
                <port type="P2_LIGHTGUN_Y">
                            <newseq type="standard">GUNCODE_4_Y</newseq>
                        </port>
                <port type="P2_BUTTON1">
                            <newseq type="standard">GUNCODE_4_BUTTON1</newseq>
                        </port>
                <port type="P2_BUTTON2">
                            <newseq type="standard">GUNCODE_4_BUTTON2</newseq>
                        </port>
                <port type="P2_BUTTON3">
                            <newseq type="standard">GUNCODE_4_BUTTON3</newseq>
                        </port>
                <port type="P2_START2">
                            <newseq type="standard">JOYCODE_8_BUTTON4</newseq>
                        </port>
                </input>
            </system>
        """

    private static let goldenB = """
        <system name="hotd">
                <input>
                <port type="P1_LIGHTGUN_X">
                            <newseq type="standard">GUNCODE_3_X</newseq>
                        </port>
                <port type="P1_LIGHTGUN_Y">
                            <newseq type="standard">GUNCODE_3_Y</newseq>
                        </port>
                <port type="P1_BUTTON1">
                            <newseq type="standard">GUNCODE_3_BUTTON2</newseq>
                        </port>
                <port type="P1_START1">
                            <newseq type="standard">JOYCODE_7_BUTTON4</newseq>
                        </port>
                <port type="P1_COIN1">
                            <newseq type="standard">JOYCODE_7_BUTTON5</newseq>
                        </port>
                <port type="P2_LIGHTGUN_X">
                            <newseq type="standard">GUNCODE_4_X</newseq>
                        </port>
                <port type="P2_LIGHTGUN_Y">
                            <newseq type="standard">GUNCODE_4_Y</newseq>
                        </port>
                <port type="P2_BUTTON1">
                            <newseq type="standard">GUNCODE_4_BUTTON2</newseq>
                        </port>
                <port type="P2_START2">
                            <newseq type="standard">JOYCODE_8_BUTTON4</newseq>
                        </port>
                <port type="P2_COIN2">
                            <newseq type="standard">JOYCODE_8_BUTTON5</newseq>
                        </port>
                </input>
            </system>
        """

    private static let goldenC = """
        <system name="hotd">
                <input>
                <port type="P1_LIGHTGUN_X">
                            <newseq type="standard">GUNCODE_3_X</newseq>
                        </port>
                <port type="P1_LIGHTGUN_Y">
                            <newseq type="standard">GUNCODE_3_Y</newseq>
                        </port>
                <port type="P1_BUTTON1">
                            <newseq type="standard">GUNCODE_3_BUTTON1</newseq>
                        </port>
                <port type="P1_BUTTON2">
                            <newseq type="standard">GUNCODE_3_BUTTON2</newseq>
                        </port>
                <port type="P1_BUTTON3">
                            <newseq type="standard">GUNCODE_3_BUTTON3</newseq>
                        </port>
                <port type="P2_LIGHTGUN_X">
                            <newseq type="standard">GUNCODE_4_X</newseq>
                        </port>
                <port type="P2_LIGHTGUN_Y">
                            <newseq type="standard">GUNCODE_4_Y</newseq>
                        </port>
                <port type="P2_BUTTON1">
                            <newseq type="standard">GUNCODE_4_BUTTON1</newseq>
                        </port>
                <port type="P2_BUTTON2">
                            <newseq type="standard">GUNCODE_4_BUTTON2</newseq>
                        </port>
                <port type="P2_BUTTON3">
                            <newseq type="standard">GUNCODE_4_BUTTON3</newseq>
                        </port>
                </input>
            </system>
        """

}
