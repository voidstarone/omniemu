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
        let ids = EmulatorProviderFactory.backends
        XCTAssertEqual(ids, ids.sorted())
        XCTAssertTrue(ids.contains("mame"))
        XCTAssertTrue(ids.contains("pcsx2"))
    }

    func testBackendDisplayNames() {
        XCTAssertEqual(PreferencesModel.backendDisplayName("mame"), "MAME")
        XCTAssertEqual(PreferencesModel.backendDisplayName("pcsx2"), "PCSX2")
        XCTAssertEqual(PreferencesModel.backendDisplayName("retroarch"), "RETROARCH")
    }

    // MARK: - Config mutation helpers

    func testDisabledRecoilAndSindenPersistAsNil() throws {
        // Values are ignored when the feature is off; nil is the documented
        // "disabled" representation in AppConfig.
        XCTAssertNil(try PreferencesModel.recoilConfig(
            enabled: false,
            host: "",
            portText: "not a port",
            existing: RecoilConfig()
        ))
        XCTAssertNil(try PreferencesModel.sindenBorderConfig(
            enabled: false,
            thicknessText: "not a number",
            existing: SindenBorderConfig()
        ))
    }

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
