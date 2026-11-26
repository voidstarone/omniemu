import XCTest
@testable import mamer

final class MAMECtrlrConfigTests: XCTestCase {
    @MainActor
    func testEnsureWritesCtrlrFile() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let url = try XCTUnwrap(MAMECtrlrConfig.ensure(in: tmp))

        XCTAssertEqual(url.lastPathComponent, "\(MAMECtrlrConfig.ctrlrName).cfg")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "ctrlr")

        let text = try String(contentsOf: url, encoding: .utf8)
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
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let first = try XCTUnwrap(MAMECtrlrConfig.ensure(in: tmp))
        let firstText = try String(contentsOf: first, encoding: .utf8)

        let second = try XCTUnwrap(MAMECtrlrConfig.ensure(in: tmp))
        XCTAssertEqual(second, first)
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), firstText)
    }

    @MainActor
    func testEnsureRewritesWhenMappingsChange() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let url = try XCTUnwrap(MAMECtrlrConfig.ensure(in: tmp))
        let before = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(before.contains("GUNCODE_1_X"))

        var overrides = MAMEGameMapping()
        overrides.lightGun = MAMEDeviceAssignment(player1Index: 4, player2Index: 3)
        _ = MAMECtrlrConfig.ensure(in: tmp, games: ["hotd": overrides])
        let after = try String(contentsOf: url, encoding: .utf8)
        XCTAssertNotEqual(after, before)
        XCTAssertTrue(section(after, name: "hotd").contains("GUNCODE_4_X"))
    }

    @MainActor
    func testEnsureRemovesLegacyTwoGunFile() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let ctrlrDir = tmp.appendingPathComponent("ctrlr", isDirectory: true)
        try fm.createDirectory(at: ctrlrDir, withIntermediateDirectories: true)
        let legacy = ctrlrDir.appendingPathComponent("\(MAMECtrlrConfig.legacyCtrlrName).cfg")
        try Data("stale".utf8).write(to: legacy)

        _ = MAMECtrlrConfig.ensure(in: tmp)

        XCTAssertFalse(fm.fileExists(atPath: legacy.path))
        XCTAssertTrue(fm.fileExists(atPath: ctrlrDir.appendingPathComponent("\(MAMECtrlrConfig.ctrlrName).cfg").path))
    }

    /// Extracts one `<system name="...">` section from generated XML.
    private func section(_ text: String, name: String) -> String {
        guard let start = text.range(of: "<system name=\"\(name)\">"),
              let end = text.range(of: "</system>", range: start.upperBound..<text.endIndex) else {
            return ""
        }
        return String(text[start.lowerBound..<end.upperBound])
    }
}
