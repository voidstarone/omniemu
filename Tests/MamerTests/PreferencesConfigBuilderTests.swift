import XCTest
@testable import mamer

/// The mapping from the Preferences draft to the config that Apply & Save
/// persists.
final class PreferencesConfigBuilderTests: XCTestCase {
    private func emulator(_ id: String) -> EmulatorConfig {
        EmulatorConfig(id: id, displayName: id.uppercased(), executable: "/usr/bin/false")
    }

    private func savedConfig() -> AppConfig {
        var config = AppConfig(
            emulators: [emulator("mame"), emulator("pcsx2")],
            disabledEmulatorIDs: ["duckstation"],
            cabinetScreenIndex: 0,
            downloadArtwork: false,
            thumbnailSystems: ["mame:megadriv": "Sega - Mega Drive - Genesis"],
            recoil: RecoilConfig(
                enabled: true,
                host: "127.0.0.1",
                port: 8000,
                gunSlots: [RecoilGunSlotConfig(serialPath: "/dev/cu.usbmodem1", driver: "rs3-reaper")]
            ),
            sindenBorder: SindenBorderConfig(enabled: true, borderThickness: 0.03),
            paths: AppPaths(
                supportDirectory: URL(fileURLWithPath: "/tmp/support"),
                cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
            )
        )
        config.setupCompleted = false
        config.gunCalibration = [
            1: GunCalibrationConfig(xMin: 100, xMax: 3900, yMin: 600, yMax: 3400, fitted: true),
            2: GunCalibrationConfig(xMin: 150, xMax: 3950, yMin: 650, yMax: 3450, fitted: true),
        ]
        config.gunMAME = GunMAMEConfig()
        return config
    }

    /// A draft that mirrors what the tabs show for `config`, untouched.
    private func draft(for config: AppConfig) -> PreferencesConfigBuilder.Draft {
        PreferencesConfigBuilder.Draft(
            emulators: config.emulators,
            directories: DirectoriesDraft(
                supportPath: config.paths.supportDirectory.path,
                cachePath: config.paths.cacheDirectory.path
            ),
            features: FeaturesDraft(
                recoilEnabled: config.recoil?.enabled ?? false,
                recoilHost: config.recoil?.host ?? "127.0.0.1",
                recoilPort: String(config.recoil?.port ?? 8000),
                sindenEnabled: config.sindenBorder?.enabled ?? false,
                sindenThickness: String(config.sindenBorder?.borderThickness ?? 0.02),
                cabinetScreen: String(config.cabinetScreenIndex),
                downloadArtwork: config.downloadArtwork,
                pinSystemCursor: config.pinSystemCursor,
                gunDaemonEnabled: config.gunDaemonEnabled,
                gunCursorEnabled: config.gunCursorEnabled,
                gameTileCaptions: config.gameTileCaptions,
                mameMappings: MAMEMappingDraft(pairs: [
                    .fightPad: .init(player1: "1", player2: "2"),
                    .gamepad: .init(player1: "1", player2: "2"),
                ])
            ),
            controllers: ControllersDraft(
                mameMappings: MAMEMappingDraft(
                    pairs: [.lightGun: .init(player1: "1", player2: "2")]
                ),
                reaperBindings: config.reaperBindings
            ),
            cabinet: CabinetDraft(hiddenControlChoiceIDs: config.hiddenControlChoiceIDs)
        )
    }

    func testSavingKeepsTheAimCalibration() throws {
        let saved = savedConfig()

        let built = try PreferencesConfigBuilder.build(saved: saved, draft: draft(for: saved))

        XCTAssertEqual(built.gunCalibration, saved.gunCalibration, "Apply & Save must not erase aim calibration")
    }

    func testSavingStoresThePlatforms() throws {
        let saved = savedConfig()
        var draft = draft(for: saved)
        draft.platforms = [PlatformConfig(key: "psx", gameDirectories: ["~/ps1"])]
        draft.consoleEmulators = ["psx": "libretro"]

        let built = try PreferencesConfigBuilder.build(saved: saved, draft: draft)

        XCTAssertEqual(built.platforms, [PlatformConfig(key: "psx", gameDirectories: [NSHomeDirectory() + "/ps1"])])
        XCTAssertEqual(built.consoleEmulators, ["psx": "libretro"])
    }

    func testSavingKeepsFieldsTheWindowDoesNotEdit() throws {
        let saved = savedConfig()

        let built = try PreferencesConfigBuilder.build(saved: saved, draft: draft(for: saved))

        XCTAssertFalse(built.setupCompleted, "setup state belongs to the wizard")
        XCTAssertEqual(built.thumbnailSystems, saved.thumbnailSystems)
        XCTAssertEqual(built.recoil?.gunSlots, saved.recoil?.gunSlots)
    }

    func testSavingAppliesTheEditedFields() throws {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.directories.supportPath = "/tmp/other-support"
        edited.directories.cachePath = "/tmp/other-cache"
        edited.features.cabinetScreen = " 2 "
        edited.features.downloadArtwork = true
        edited.features.pinSystemCursor = false
        edited.features.gunDaemonEnabled = true
        edited.features.gunCursorEnabled = true
        edited.features.recoilPort = "9000"
        edited.features.sindenThickness = "0.045"
        edited.controllers.mameMappings.pairs[.lightGun] = MAMEMappingDraft.Pair(player1: "4", player2: "5")
        edited.cabinet.hiddenControlChoiceIDs = ["gamepad", "flightStick"]

        let built = try PreferencesConfigBuilder.build(saved: saved, draft: edited)

        XCTAssertEqual(built.paths.supportDirectory.path, "/tmp/other-support")
        XCTAssertEqual(built.paths.cacheDirectory.path, "/tmp/other-cache")
        XCTAssertEqual(built.cabinetScreenIndex, 2)
        XCTAssertTrue(built.downloadArtwork)
        XCTAssertFalse(built.pinSystemCursor)
        XCTAssertTrue(built.gunDaemonEnabled)
        XCTAssertTrue(built.gunCursorEnabled)
        XCTAssertEqual(built.recoil?.port, 9000)
        XCTAssertEqual(built.sindenBorder?.borderThickness ?? 0, 0.045, accuracy: 0.000_001)
        XCTAssertEqual(built.mameMappings?.lightGun, MAMEDeviceAssignment(player1Index: 4, player2Index: 5))
        XCTAssertNil(built.gunMAME, "the legacy mouse indices are dropped on save, as before")
        XCTAssertEqual(built.hiddenControlChoiceIDs, ["gamepad", "flightStick"])
    }

    func testInvalidCabinetScreenIsRejected() {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.features.cabinetScreen = "two"

        XCTAssertThrowsError(try PreferencesConfigBuilder.build(saved: saved, draft: edited))
    }

    func testFeaturesAndControllersMappingsMerge() throws {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.features.mameMappings.pairs[.fightPad] = MAMEMappingDraft.Pair(player1: "3", player2: "4")
        edited.controllers.mameMappings.gunSticks = MAMEMappingDraft.Pair(player1: "2", player2: "3")

        let built = try PreferencesConfigBuilder.build(saved: saved, draft: edited)

        XCTAssertEqual(built.mameMappings?.fightPad, MAMEDeviceAssignment(player1Index: 3, player2Index: 4))
        XCTAssertEqual(built.mameMappings?.gunSticks, MAMEDeviceAssignment(player1Index: 2, player2Index: 3))
        XCTAssertEqual(built.mameMappings?.lightGun, MAMEDeviceAssignment(player1Index: 1, player2Index: 2))
    }

    func testRemovedEmulatorJoinsTheDisabledList() throws {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.emulators = [emulator("mame")]

        let built = try PreferencesConfigBuilder.build(saved: saved, draft: edited)

        XCTAssertEqual(built.emulators.map(\.id), ["mame"])
        XCTAssertEqual(built.disabledEmulatorIDs, ["duckstation", "pcsx2"])
    }

    func testUncheckingFeaturesKeepsTheirSettings() throws {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.features.recoilEnabled = false
        edited.features.sindenEnabled = false

        let built = try PreferencesConfigBuilder.build(saved: saved, draft: edited)

        XCTAssertEqual(built.recoil?.enabled, false)
        XCTAssertEqual(built.recoil?.gunSlots, saved.recoil?.gunSlots)
        XCTAssertEqual(built.sindenBorder?.enabled, false)
        XCTAssertEqual(built.sindenBorder?.borderThickness ?? 0, 0.03, accuracy: 0.000_001)
    }

    func testEmptyDirectoriesAreRejected() {
        let saved = savedConfig()
        var noSupport = draft(for: saved)
        noSupport.directories.supportPath = ""
        var noCache = draft(for: saved)
        noCache.directories.cachePath = ""

        XCTAssertThrowsError(try PreferencesConfigBuilder.build(saved: saved, draft: noSupport)) { error in
            XCTAssertEqual(
                (error as? PreferencesModel.ValidationError)?.message,
                "Support directory cannot be empty."
            )
        }
        XCTAssertThrowsError(try PreferencesConfigBuilder.build(saved: saved, draft: noCache)) { error in
            XCTAssertEqual(
                (error as? PreferencesModel.ValidationError)?.message,
                "Cache directory cannot be empty."
            )
        }
    }
}
