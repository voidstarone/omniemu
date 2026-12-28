import XCTest
@testable import mamer

final class SetupWizardTests: XCTestCase {
    private func emulator(_ id: String) -> EmulatorConfig {
        EmulatorConfig(id: id, displayName: id.uppercased(), executable: "/usr/bin/false")
    }

    private func baseConfig(emulators: [EmulatorConfig] = []) -> AppConfig {
        AppConfig(
            emulators: emulators,
            disabledEmulatorIDs: [],
            cabinetScreenIndex: 0,
            downloadArtwork: false,
            thumbnailSystems: [:],
            recoil: RecoilConfig(),
            sindenBorder: SindenBorderConfig(),
            paths: AppPaths(
                supportDirectory: URL(fileURLWithPath: "/tmp/support"),
                cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
            ),
            configDirectory: URL(fileURLWithPath: "/tmp/support")
        )
    }

    // MARK: - SetupSelection.apply

    func testApplyKeepsSelectedEmulatorsAndMarksSetupComplete() {
        let mame = emulator("mame")
        let pcsx2 = emulator("pcsx2")
        let updated = SetupSelection.apply(base: baseConfig(), selected: [mame, pcsx2], disabledIDs: ["duckstation"])

        XCTAssertEqual(updated.emulators.map(\.id), ["mame", "pcsx2"])
        XCTAssertEqual(updated.disabledEmulatorIDs, ["duckstation"])
        XCTAssertTrue(updated.setupCompleted)
    }

    func testApplyListsThePlatformsOfTheChosenEmulatorsOnly() {
        var pcsx2 = emulator("pcsx2")
        pcsx2.mediaDirectories = [MediaDirectoryConfig(path: "/ps2")]
        var base = baseConfig(emulators: [emulator("rpcs3")])
        base.setupCompleted = false
        base.platforms = [PlatformConfig(key: "ps3")]

        let updated = SetupSelection.apply(base: base, selected: [pcsx2], disabledIDs: ["rpcs3"])

        XCTAssertEqual(updated.platforms, [PlatformConfig(key: "ps2", gameDirectories: ["/ps2"])])
        XCTAssertEqual(updated.emulators[0].mediaDirectories, [])
    }

    func testApplyPreservesOtherConfigFields() {
        var base = baseConfig()
        base.downloadArtwork = true
        base.cabinetScreenIndex = 1
        base.recoil?.port = 9999

        let updated = SetupSelection.apply(base: base, selected: [emulator("mame")], disabledIDs: [])

        XCTAssertTrue(updated.downloadArtwork)
        XCTAssertEqual(updated.cabinetScreenIndex, 1)
        XCTAssertEqual(updated.recoil?.port, 9999)
    }

    func testApplyMergesDisabledIDs() {
        let updated = SetupSelection.apply(
            base: baseConfig(),
            selected: [emulator("mame")],
            disabledIDs: []
        )
        let updatedAgain = SetupSelection.apply(
            base: updated,
            selected: [emulator("mame")],
            disabledIDs: ["pcsx2"]
        )
        XCTAssertEqual(updatedAgain.disabledEmulatorIDs, ["pcsx2"])
    }

    // MARK: - SetupSelection.choices

    func testChoicesFollowTheCurrentCheckboxState() {
        let detected: [(id: String, config: EmulatorConfig?)] = [
            (id: "mame", config: Optional(emulator("mame"))),
            (id: "pcsx2", config: Optional(emulator("pcsx2"))),
            (id: "duckstation", config: nil),
        ]

        let choices = SetupSelection.choices(detected: detected, unchecked: ["pcsx2"])

        XCTAssertEqual(choices.selected.map(\.id), ["mame"], "an unchecked emulator must not be saved")
        XCTAssertEqual(choices.disabledIDs, ["pcsx2"], "only detected-and-unchecked backends are disabled")
    }

    func testChoicesKeepAReCheckedEmulator() {
        let detected: [(id: String, config: EmulatorConfig?)] = [
            (id: "mame", config: Optional(emulator("mame"))),
            (id: "pcsx2", config: Optional(emulator("pcsx2"))),
        ]

        let choices = SetupSelection.choices(detected: detected, unchecked: [])

        XCTAssertEqual(choices.selected.map(\.id), ["mame", "pcsx2"])
        XCTAssertEqual(choices.disabledIDs, [])
    }

    // MARK: - Finishing

    @MainActor
    func testFailedSaveReportsTheErrorAndDoesNotComplete() {
        let outcome = WizardOutcome()
        let wizard = SetupWizardWindowController(
            config: baseConfig(),
            fs: WriteFailingFS(),
            home: FakeFS().homeDirectory,
            application: ConfigSurroundings.fixture.application,
            installers: EmulatorInstallerCatalog(all: []),
            presentSaveFailure: { outcome.reported = $0 },
            lightGuns: LightGunSetupHarness().controller,
            onComplete: { outcome.completed = $0 }
        )

        wizard.finish()

        XCTAssertNotNil(outcome.reported, "the user must be told the setup was not saved")
        XCTAssertNil(outcome.completed, "an unsaved setup must not be treated as finished")
    }

    @MainActor
    func testSuccessfulSaveCompletesWithSetupMarkedDone() {
        let outcome = WizardOutcome()
        let wizard = SetupWizardWindowController(
            config: baseConfig(),
            fs: FakeFS(),
            home: FakeFS().homeDirectory,
            application: ConfigSurroundings.fixture.application,
            installers: EmulatorInstallerCatalog(all: []),
            presentSaveFailure: { outcome.reported = $0 },
            lightGuns: LightGunSetupHarness().controller,
            onComplete: { outcome.completed = $0 }
        )

        wizard.finish()

        XCTAssertNil(outcome.reported)
        XCTAssertEqual(outcome.completed?.setupCompleted, true)
    }

    @MainActor
    func testConnectedGunBlocksSkipAndFinishUntilSetUp() {
        let outcome = WizardOutcome()
        let harness = LightGunSetupHarness()
        harness.detector.connected = true
        harness.driver.stateAfterStart = .needsApproval
        let wizard = SetupWizardWindowController(
            config: baseConfig(),
            fs: FakeFS(),
            home: FakeFS().homeDirectory,
            application: ConfigSurroundings.fixture.application,
            installers: EmulatorInstallerCatalog(all: []),
            presentSaveFailure: { outcome.reported = $0 },
            lightGuns: harness.controller,
            onComplete: { outcome.completed = $0 }
        )
        harness.controller.refresh()

        wizard.skipLightGuns()
        wizard.finish()
        XCTAssertNil(outcome.completed, "a connected gun must be set up before leaving")

        harness.driver.state = .activated
        harness.controller.refresh()
        wizard.finish()
        XCTAssertEqual(outcome.completed?.gunDaemonEnabled, true)
    }

    @MainActor
    func testSkippingLightGunsWithoutAGunLeavesThemOff() {
        let outcome = WizardOutcome()
        let wizard = SetupWizardWindowController(
            config: baseConfig(),
            fs: FakeFS(),
            home: FakeFS().homeDirectory,
            application: ConfigSurroundings.fixture.application,
            installers: EmulatorInstallerCatalog(all: []),
            presentSaveFailure: { outcome.reported = $0 },
            lightGuns: LightGunSetupHarness().controller,
            onComplete: { outcome.completed = $0 }
        )

        wizard.skipLightGuns()

        XCTAssertEqual(outcome.completed?.setupCompleted, true)
        XCTAssertEqual(outcome.completed?.gunDaemonEnabled, false)
    }

    func testApplyTurnsLightGunsOnOnlyWhenSetUp() {
        XCTAssertTrue(SetupSelection.apply(base: baseConfig(), selected: [], disabledIDs: [], lightGunsEnabled: true).gunDaemonEnabled)
        XCTAssertFalse(SetupSelection.apply(base: baseConfig(), selected: [], disabledIDs: []).gunDaemonEnabled)
    }

    // MARK: - Legacy config decoding

    /// Configs written before the wizard existed have no setupCompleted key
    /// and must be treated as already set up.
    func testLegacyConfigWithoutSetupCompletedDecodesAsComplete() throws {
        let json = """
        {
            "emulators": [],
            "disabledEmulatorIDs": [],
            "cabinetScreenIndex": 0,
            "downloadArtwork": false,
            "thumbnailSystems": {}
        }
        """
        let decoded = try JSONDecoder.forConfig().decode(AppConfig.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.setupCompleted)
    }

    func testFreshDefaultsRequireSetup() {
        let config = AppConfig.makeDefault(
            fs: NoEmulatorsFS(),
            paths: AppPaths(
                supportDirectory: URL(fileURLWithPath: "/tmp/support"),
                cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
            ),
            detectEmulators: { EmulatorDetector.detect(fs: $0, home: FakeFS().homeDirectory, application: ConfigSurroundings.fixture.application) }
        )
        XCTAssertFalse(config.setupCompleted)
    }

    private struct NoEmulatorsFS: FileSystem {
        func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool { false }
        func isExecutableFile(atPath path: String) -> Bool { false }
        func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] { [] }
        func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {}
        func removeItem(at url: URL) throws {}
        func readData(from url: URL) throws -> Data { throw CocoaError(.fileReadNoSuchFile) }
        func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {}
    }
}

/// What the wizard reported back when Finish ran.
@MainActor
private final class WizardOutcome {
    var completed: AppConfig?
    var reported: Error?
}

/// In-memory FileSystem that holds nothing and refuses every write, for the
/// "config could not be saved" paths.
private final class WriteFailingFS: FileSystem, @unchecked Sendable {
    var temporaryDirectory: URL { URL(fileURLWithPath: "/fake-fs/tmp", isDirectory: true) }

    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool { false }

    func isExecutableFile(atPath path: String) -> Bool { false }

    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
        []
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {}

    func removeItem(at url: URL) throws {}

    func readData(from url: URL) throws -> Data {
        throw CocoaError(.fileReadNoSuchFile)
    }

    func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {
        throw CocoaError(.fileWriteNoPermission)
    }

    func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws {
        throw CocoaError(.fileWriteNoPermission)
    }

    func mountedVolumeRoots() -> Set<String> { [] }
}
