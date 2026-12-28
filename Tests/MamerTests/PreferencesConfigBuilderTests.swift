import XCTest
@testable import mamer

/// The mapping from the Preferences draft to the config that is saved
/// and applied.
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
            ),
            configDirectory: URL(fileURLWithPath: "/tmp/support")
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
            cabinet: CabinetDraft(hiddenControlChoiceIDs: config.hiddenControlChoiceIDs)
        )
    }

    func testSavingKeepsTheAimCalibration() throws {
        let saved = savedConfig()

        let built = PreferencesConfigBuilder.build(saved: saved, draft: draft(for: saved), directoryExists: { _ in true }).config

        XCTAssertEqual(built.gunCalibration, saved.gunCalibration, "must not erase aim calibration")
    }

    func testSavingStoresThePlatforms() throws {
        let saved = savedConfig()
        var draft = draft(for: saved)
        draft.platforms = [PlatformConfig(key: "psx", gameDirectories: ["~/ps1"])]
        draft.consoleEmulators = ["psx": "libretro"]

        let built = PreferencesConfigBuilder.build(saved: saved, draft: draft, directoryExists: { _ in true }).config

        XCTAssertEqual(built.platforms, [PlatformConfig(key: "psx", gameDirectories: [("~/ps1" as NSString).expandingTildeInPath])])
        XCTAssertEqual(built.consoleEmulators, ["psx": "libretro"])
    }

    func testSavingKeepsFieldsTheWindowDoesNotEdit() throws {
        let saved = savedConfig()

        let built = PreferencesConfigBuilder.build(saved: saved, draft: draft(for: saved), directoryExists: { _ in true }).config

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
        edited.cabinet.hiddenControlChoiceIDs = ["gamepad", "flightStick"]

        let built = PreferencesConfigBuilder.build(saved: saved, draft: edited, directoryExists: { _ in true }).config

        XCTAssertEqual(built.paths.supportDirectory.path, "/tmp/other-support")
        XCTAssertEqual(built.paths.cacheDirectory.path, "/tmp/other-cache")
        XCTAssertEqual(built.cabinetScreenIndex, 2)
        XCTAssertTrue(built.downloadArtwork)
        XCTAssertFalse(built.pinSystemCursor)
        XCTAssertTrue(built.gunDaemonEnabled)
        XCTAssertTrue(built.gunCursorEnabled)
        XCTAssertEqual(built.recoil?.port, 9000)
        XCTAssertEqual(built.sindenBorder?.borderThickness ?? 0, 0.045, accuracy: 0.000_001)
        XCTAssertNil(built.gunMAME, "the legacy mouse indices are dropped on save, as before")
        XCTAssertEqual(built.hiddenControlChoiceIDs, ["gamepad", "flightStick"])
    }

    func testAnInvalidValueKeepsItsOwnSettingAndLetsTheOthersApply() {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.features.cabinetScreen = "two"
        edited.features.recoilPort = "none"
        edited.features.downloadArtwork = true

        let result = PreferencesConfigBuilder.build(saved: saved, draft: edited, directoryExists: { _ in true })

        XCTAssertEqual(result.problems.count, 2)
        XCTAssertEqual(result.config.cabinetScreenIndex, 0)
        XCTAssertEqual(result.config.recoil?.port, 8000)
        XCTAssertTrue(result.config.downloadArtwork)
    }

    func testSavingJoystickNumbersKeepsTheGunNumbers() throws {
        var saved = savedConfig()
        let guns = MAMEDeviceAssignment(player1Index: 4, player2Index: 5)
        saved.mameMappings = MAMEMappingConfig(lightGun: guns)
        var edited = draft(for: saved)
        edited.features.mameMappings.pairs[.fightPad] = MAMEMappingDraft.Pair(player1: "3", player2: "4")

        let built = PreferencesConfigBuilder.build(saved: saved, draft: edited, directoryExists: { _ in true }).config

        XCTAssertEqual(built.mameMappings?.fightPad, MAMEDeviceAssignment(player1Index: 3, player2Index: 4))
        XCTAssertEqual(built.mameMappings?.lightGun, guns)
    }

    func testRemovedEmulatorJoinsTheDisabledList() throws {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.emulators = [emulator("mame")]

        let built = PreferencesConfigBuilder.build(saved: saved, draft: edited, directoryExists: { _ in true }).config

        XCTAssertEqual(built.emulators.map(\.id), ["mame"])
        XCTAssertEqual(built.disabledEmulatorIDs, ["duckstation", "pcsx2"])
    }

    func testUncheckingFeaturesKeepsTheirSettings() throws {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.features.recoilEnabled = false
        edited.features.sindenEnabled = false

        let built = PreferencesConfigBuilder.build(saved: saved, draft: edited, directoryExists: { _ in true }).config

        XCTAssertEqual(built.recoil?.enabled, false)
        XCTAssertEqual(built.recoil?.gunSlots, saved.recoil?.gunSlots)
        XCTAssertEqual(built.sindenBorder?.enabled, false)
        XCTAssertEqual(built.sindenBorder?.borderThickness ?? 0, 0.03, accuracy: 0.000_001)
    }

    func testEmptyAndMissingDirectoriesAreRejected() {
        let saved = savedConfig()
        var edited = draft(for: saved)
        edited.directories = DirectoriesDraft(supportPath: "", cachePath: "/tmp/typo")

        let result = PreferencesConfigBuilder.build(saved: saved, draft: edited, directoryExists: { _ in false })

        XCTAssertEqual(result.config.paths, saved.paths)
        XCTAssertEqual(result.problems, [
            "Support directory cannot be empty.",
            "Cache directory /tmp/typo does not exist; still using /tmp/cache.",
        ])
    }

    func testAnUntouchedDirectoryNeedNotExistYet() {
        let saved = savedConfig()
        let result = PreferencesConfigBuilder.build(saved: saved, draft: draft(for: saved), directoryExists: { _ in false })
        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(result.config.paths, saved.paths)
    }
}
