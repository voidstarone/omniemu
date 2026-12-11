import XCTest
@testable import mamer

/// AppKit-free tests for the pure logic behind the Preferences window.
final class PreferencesTests: XCTestCase {
    // MARK: - Argument parsing / formatting

    func testParseArgumentsSplitsOnWhitespaceAndDropsEmptyTokens() {
        XCTAssertEqual(
            PreferencesModel.parseArguments("  -rompath   /tmp/roms\t-noautosave "),
            ["-rompath", "/tmp/roms", "-noautosave"]
        )
        XCTAssertEqual(PreferencesModel.parseArguments(""), [])
        XCTAssertEqual(PreferencesModel.parseArguments("   \n\t "), [])
    }

    func testParseArgumentsHonorsQuotesAndEscapes() {
        XCTAssertEqual(
            PreferencesModel.parseArguments("-name \"My Game\" 'second value'"),
            ["-name", "My Game", "second value"]
        )
        XCTAssertEqual(PreferencesModel.parseArguments("a\\ b"), ["a b"])
        XCTAssertEqual(PreferencesModel.parseArguments("\"\""), [""])
    }

    func testFormatArgumentsRoundTripsTokens() {
        let arguments = ["-a", "two words", "", "quote\"inside", "back\\slash", "single'quote"]
        let formatted = PreferencesModel.formatArguments(arguments)
        XCTAssertEqual(PreferencesModel.parseArguments(formatted), arguments)
        XCTAssertEqual(PreferencesModel.formatArguments([]), "")
    }

    // MARK: - Backend registry

    @MainActor
    func testBackendIDsAreExposedAndSorted() {
        let ids = EmulatorProviderFactory.backendIDs
        XCTAssertEqual(ids, ids.sorted())
        XCTAssertTrue(ids.contains("mame"))
        XCTAssertTrue(ids.contains("pcsx2"))
    }

    func testBackendDisplayNames() {
        XCTAssertEqual(PreferencesModel.backendDisplayName("mame"), "MAME")
        XCTAssertEqual(PreferencesModel.backendDisplayName("pcsx2"), "PCSX2")
        XCTAssertEqual(PreferencesModel.backendDisplayName("retroarch"), "RetroArch")
    }

    // MARK: - Config mutation helpers

    func testDisabledRecoilKeepsExistingSettingsWithEnabledOff() throws {
        let slots = [RecoilGunSlotConfig(serialPath: "/dev/cu.usbmodem1", driver: "rs3-reaper")]
        let existing = RecoilConfig(
            enabled: true,
            host: "10.0.0.5",
            port: 9001,
            gunSlots: slots,
            gunSerialPaths: [],
            screenMode: "4:3"
        )

        // The field values are ignored when the feature is off.
        let config = try XCTUnwrap(PreferencesModel.recoilConfig(
            enabled: false,
            host: "",
            portText: "not a port",
            existing: existing
        ))

        XCTAssertFalse(config.enabled)
        XCTAssertEqual(config.host, "10.0.0.5")
        XCTAssertEqual(config.port, 9001)
        XCTAssertEqual(config.gunSlots, slots, "unchecking recoil must not erase the gun slots")
        XCTAssertEqual(config.screenMode, "4:3")
    }

    func testDisabledSindenKeepsExistingThicknessWithEnabledOff() throws {
        let config = try XCTUnwrap(PreferencesModel.sindenBorderConfig(
            enabled: false,
            thicknessText: "not a number",
            existing: SindenBorderConfig(enabled: true, borderThickness: 0.04)
        ))

        XCTAssertFalse(config.enabled)
        XCTAssertEqual(config.borderThickness, 0.04, accuracy: 0.000_001)
    }

    func testDisabledFeaturesWithNothingSavedStayNil() throws {
        XCTAssertNil(try PreferencesModel.recoilConfig(
            enabled: false, host: "", portText: "not a port", existing: nil
        ))
        XCTAssertNil(try PreferencesModel.sindenBorderConfig(
            enabled: false, thicknessText: "not a number", existing: nil
        ))
    }

    // MARK: - Draft lifecycle

    func testDirtyDraftSurvivesBeingHidden() {
        // The calibration buttons order the window out without the save
        // prompt; reopening must not throw the unsaved edits away.
        XCTAssertFalse(PreferencesModel.shouldReloadDraft(windowVisible: false, isDirty: true))
    }

    func testCleanClosedDraftReloadsFromSavedConfig() {
        XCTAssertTrue(PreferencesModel.shouldReloadDraft(windowVisible: false, isDirty: false))
    }

    func testVisibleWindowKeepsItsDraft() {
        XCTAssertFalse(PreferencesModel.shouldReloadDraft(windowVisible: true, isDirty: false))
        XCTAssertFalse(PreferencesModel.shouldReloadDraft(windowVisible: true, isDirty: true))
    }

    // MARK: - Config mutation helpers (enabled)

    func testEnabledRecoilPreservesUntouchedSettings() throws {
        let slots = [RecoilGunSlotConfig(serialPath: "/dev/cu.usbmodem1", driver: "rs3-reaper")]
        let existing = RecoilConfig(
            enabled: false,
            host: "old-host",
            port: 1,
            gunSlots: slots,
            gunSerialPaths: [],
            screenMode: "16:9"
        )

        let config = try XCTUnwrap(PreferencesModel.recoilConfig(
            enabled: true,
            host: "  192.168.1.9 ",
            portText: " 9000 ",
            existing: existing
        ))

        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.host, "192.168.1.9")
        XCTAssertEqual(config.port, 9000)
        XCTAssertEqual(config.gunSlots, slots, "gun slots are edited elsewhere and must survive")
        XCTAssertEqual(config.screenMode, "16:9")
    }

    func testRecoilValidationRejectsBadHostAndPort() {
        XCTAssertThrowsError(try PreferencesModel.recoilConfig(
            enabled: true, host: " ", portText: "8000", existing: nil
        )) { error in
            XCTAssertEqual(
                (error as? PreferencesModel.ValidationError)?.message,
                "Recoil host cannot be empty."
            )
        }
        XCTAssertThrowsError(try PreferencesModel.recoilConfig(
            enabled: true, host: "127.0.0.1", portText: "0", existing: nil
        ))
        XCTAssertThrowsError(try PreferencesModel.recoilConfig(
            enabled: true, host: "127.0.0.1", portText: "70000", existing: nil
        ))
        XCTAssertThrowsError(try PreferencesModel.recoilConfig(
            enabled: true, host: "127.0.0.1", portText: "abc", existing: nil
        ))
    }

    func testSindenValidationAndExistingSettings() throws {
        let config = try XCTUnwrap(PreferencesModel.sindenBorderConfig(
            enabled: true,
            thicknessText: " 0.035 ",
            existing: SindenBorderConfig(enabled: false, borderThickness: 0.01)
        ))
        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.borderThickness, 0.035, accuracy: 0.000_001)

        XCTAssertThrowsError(try PreferencesModel.sindenBorderConfig(
            enabled: true, thicknessText: "0", existing: nil
        ))
        XCTAssertThrowsError(try PreferencesModel.sindenBorderConfig(
            enabled: true, thicknessText: "-0.01", existing: nil
        ))
        XCTAssertThrowsError(try PreferencesModel.sindenBorderConfig(
            enabled: true, thicknessText: "1", existing: nil
        ))
        XCTAssertThrowsError(try PreferencesModel.sindenBorderConfig(
            enabled: true, thicknessText: "thick", existing: nil
        ))
    }

    /// Runs the eight raw entries through the typed draft the tabs produce.
    private func mappings(
        gunP1Text: String, gunP2Text: String,
        gunStickP1Text: String, gunStickP2Text: String,
        fightP1Text: String, fightP2Text: String,
        gamepadP1Text: String, gamepadP2Text: String,
        existing: MAMEMappingConfig?
    ) throws -> MAMEMappingConfig? {
        let draft = MAMEMappingDraft(
            pairs: [
                .lightGun: .init(player1: gunP1Text, player2: gunP2Text),
                .fightPad: .init(player1: fightP1Text, player2: fightP2Text),
                .gamepad: .init(player1: gamepadP1Text, player2: gamepadP2Text),
            ],
            gunSticks: .init(player1: gunStickP1Text, player2: gunStickP2Text)
        )
        return try PreferencesModel.mameMappingsConfig(draft: draft, existing: existing)
    }

    func testMAMEMappingsConfigParsing() throws {
        let config = try XCTUnwrap(mappings(
            gunP1Text: " 4 ", gunP2Text: "5",
            gunStickP1Text: "2", gunStickP2Text: "3",
            fightP1Text: "1", fightP2Text: "2",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: nil
        ))
        XCTAssertEqual(config.lightGun, MAMEDeviceAssignment(player1Index: 4, player2Index: 5))
        XCTAssertEqual(config.fightPad, MAMEDeviceAssignment(player1Index: 1, player2Index: 2))
        XCTAssertEqual(config.gunSticks, MAMEDeviceAssignment(player1Index: 2, player2Index: 3))
        // An untouched pair falls back to the built-in defaults.
        XCTAssertEqual(config.gamepad, MAMEMappingConfig().gamepad)

        // All fields blank means "use the defaults" (nil).
        XCTAssertNil(try mappings(
            gunP1Text: "", gunP2Text: " ",
            gunStickP1Text: "", gunStickP2Text: "",
            fightP1Text: "", fightP2Text: "",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: nil
        ))
        // A blank pair keeps the existing value for that kind.
        let kept = try XCTUnwrap(mappings(
            gunP1Text: "6", gunP2Text: "7",
            gunStickP1Text: "", gunStickP2Text: "",
            fightP1Text: "", fightP2Text: "",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: MAMEMappingConfig()
        ))
        XCTAssertEqual(kept.lightGun, MAMEDeviceAssignment(player1Index: 6, player2Index: 7))
        XCTAssertEqual(kept.fightPad, MAMEMappingConfig().fightPad)

        let blank = try mappings(
            gunP1Text: "", gunP2Text: "",
            gunStickP1Text: "", gunStickP2Text: "",
            fightP1Text: "", fightP2Text: "",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: nil
        )
        XCTAssertNil(blank)

        XCTAssertThrowsError(try mappings(
            gunP1Text: "3", gunP2Text: "",
            gunStickP1Text: "", gunStickP2Text: "",
            fightP1Text: "", fightP2Text: "",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: nil
        ))
        XCTAssertThrowsError(try mappings(
            gunP1Text: "one", gunP2Text: "4",
            gunStickP1Text: "", gunStickP2Text: "",
            fightP1Text: "", fightP2Text: "",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: nil
        ))
        // Gun devices start at 1 like joysticks (GUNCODE_1 is the first
        // lightgun device; there is no system-pointer slot).
        XCTAssertThrowsError(try mappings(
            gunP1Text: "0", gunP2Text: "4",
            gunStickP1Text: "", gunStickP2Text: "",
            fightP1Text: "", fightP2Text: "",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: nil
        ))
        XCTAssertThrowsError(try mappings(
            gunP1Text: "4", gunP2Text: "4",
            gunStickP1Text: "", gunStickP2Text: "",
            fightP1Text: "", fightP2Text: "",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: nil
        ))
        // Joysticks start at 1.
        XCTAssertThrowsError(try mappings(
            gunP1Text: "", gunP2Text: "",
            gunStickP1Text: "", gunStickP2Text: "",
            fightP1Text: "0", fightP2Text: "2",
            gamepadP1Text: "", gamepadP2Text: "",
            existing: nil
        ))
    }

    func testCabinetScreenIndexParsing() throws {
        XCTAssertEqual(try PreferencesModel.cabinetScreenIndex(" 2 "), 2)
        XCTAssertEqual(try PreferencesModel.cabinetScreenIndex("0"), 0)
        XCTAssertThrowsError(try PreferencesModel.cabinetScreenIndex("-1"))
        XCTAssertThrowsError(try PreferencesModel.cabinetScreenIndex(""))
        XCTAssertThrowsError(try PreferencesModel.cabinetScreenIndex("one"))
    }

    func testNormalizedEmulatorExpandsTildeAndTrimsGroup() {
        let emulator = EmulatorConfig(
            id: "mame",
            displayName: "MAME",
            executable: "~/bin/mame",
            mediaDirectories: [
                MediaDirectoryConfig(path: "~/roms", group: "  megadriv  "),
                MediaDirectoryConfig(path: "/Volumes/roms", group: "   "),
            ],
            artworkDirectories: ["~/snap"],
            extraArgs: ["-a"],
            lightgunExtraArgs: ["-lightgun"]
        )

        let normalized = PreferencesModel.normalizedEmulator(emulator)

        XCTAssertEqual(normalized.executable, ("~/bin/mame" as NSString).expandingTildeInPath)
        XCTAssertEqual(normalized.mediaDirectories[0].path, ("~/roms" as NSString).expandingTildeInPath)
        XCTAssertEqual(normalized.mediaDirectories[0].group, "megadriv")
        XCTAssertNil(normalized.mediaDirectories[1].group)
        XCTAssertEqual(normalized.artworkDirectories, [("~/snap" as NSString).expandingTildeInPath])
        XCTAssertEqual(normalized.extraArgs, ["-a"])
        XCTAssertEqual(normalized.lightgunExtraArgs, ["-lightgun"])
    }
}
