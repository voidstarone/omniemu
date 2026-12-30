import XCTest
@testable import OmniEmu

final class SetupAssistantTests: XCTestCase {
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

    // MARK: - Moving through the screens

    @MainActor
    private func makeAssistant(
        fs: FileSystem = FakeFS(),
        outcome: SetupOutcome,
        harness: LightGunSetupHarness? = LightGunSetupHarness(),
        intro: TimeInterval? = nil
    ) -> SetupAssistantWindowController {
        SetupAssistantWindowController(
            config: baseConfig(),
            fs: fs,
            choices: SetupChoices(detect: { [] }, installers: EmulatorInstallerCatalog(all: []), cores: FakeSetupCores()),
            lightGuns: harness?.controller,
            motion: SetupAssistantWindowController.Motion(intro: intro, isReduced: true),
            presentSaveFailure: { outcome.reported = $0 },
            onComplete: { outcome.completed = $0 }
        )
    }

    @MainActor
    private func goToTheEnd(_ assistant: SetupAssistantWindowController) {
        while assistant.step != .ready { assistant.goForward() }
    }

    @MainActor
    func testScreensFollowEachOtherAndGoBack() {
        let assistant = makeAssistant(outcome: SetupOutcome(), intro: 60)
        var steps = [assistant.step]
        while assistant.step != .ready {
            assistant.goForward()
            steps.append(assistant.step)
        }
        XCTAssertEqual(steps, [.intro, .welcome, .emulators, .lightGuns, .ready])

        for _ in 0 ..< 5 { assistant.goBack() }
        XCTAssertEqual(assistant.step, .welcome, "the intro plays once")
    }

    @MainActor
    func testWithoutLightGunsTheirScreenIsLeftOut() {
        let outcome = SetupOutcome()
        let assistant = makeAssistant(outcome: outcome, harness: nil)
        var steps = [assistant.step]
        while assistant.step != .ready {
            assistant.goForward()
            steps.append(assistant.step)
        }
        XCTAssertEqual(steps, [.welcome, .emulators, .ready])
        assistant.goBack()
        XCTAssertEqual(assistant.step, .emulators)
        goToTheEnd(assistant)
        assistant.goForward()
        XCTAssertEqual(outcome.completed?.setupCompleted, true)
    }

    @MainActor
    func testFailedSaveReportsTheErrorAndDoesNotComplete() {
        let outcome = SetupOutcome()
        let assistant = makeAssistant(fs: WriteFailingFS(), outcome: outcome)
        goToTheEnd(assistant)
        assistant.goForward()

        XCTAssertNotNil(outcome.reported, "the user must be told the setup was not saved")
        XCTAssertNil(outcome.completed, "an unsaved setup must not be treated as finished")
    }

    @MainActor
    func testSuccessfulSaveCompletesWithSetupMarkedDone() {
        let outcome = SetupOutcome()
        let assistant = makeAssistant(outcome: outcome)
        goToTheEnd(assistant)
        XCTAssertNil(outcome.completed)
        assistant.goForward()

        XCTAssertNil(outcome.reported)
        XCTAssertEqual(outcome.completed?.setupCompleted, true)
        XCTAssertEqual(outcome.completed?.gunDaemonEnabled, false, "no gun, and light guns were left off")
    }

    @MainActor
    func testConnectedGunHoldsTheUserUntilItIsSetUp() {
        let outcome = SetupOutcome()
        let harness = LightGunSetupHarness()
        harness.detector.connected = true
        harness.driver.stateAfterStart = .needsApproval
        let assistant = makeAssistant(outcome: outcome, harness: harness)
        for _ in 0 ..< 5 { assistant.goForward() }
        XCTAssertEqual(assistant.step, .lightGuns, "a connected gun must be set up before leaving")

        harness.driver.state = .activated
        harness.controller.refresh()
        goToTheEnd(assistant)
        assistant.goForward()
        XCTAssertEqual(outcome.completed?.gunDaemonEnabled, true)
    }

    @MainActor
    func testAGunPluggedInOnTheLastScreenIsSetUpFirst() {
        let outcome = SetupOutcome()
        let harness = LightGunSetupHarness()
        harness.driver.stateAfterStart = .needsApproval
        let assistant = makeAssistant(outcome: outcome, harness: harness)
        goToTheEnd(assistant)
        harness.detector.connected = true
        assistant.goForward()

        XCTAssertNil(outcome.completed)
        XCTAssertEqual(assistant.step, .lightGuns)
    }

    func testApplyTurnsLightGunsOnOnlyWhenSetUp() {
        XCTAssertTrue(SetupSelection.apply(base: baseConfig(), selected: [], disabledIDs: [], lightGunsEnabled: true).gunDaemonEnabled)
        XCTAssertFalse(SetupSelection.apply(base: baseConfig(), selected: [], disabledIDs: []).gunDaemonEnabled)
    }

    // MARK: - Legacy config decoding

    /// Configs written before setup existed have no setupCompleted key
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

/// What the assistant reported back when Go ran.
@MainActor
private final class SetupOutcome {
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
