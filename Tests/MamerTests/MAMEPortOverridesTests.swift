import XCTest
@testable import mamer

final class MAMEPortOverridesTests: XCTestCase {
    // MARK: - Validation and normalization

    func testValidatedNormalizesCaseAndWhitespace() throws {
        let entry = try MAMEPortOverrides.validated(port: " p1_button1 ", sequence: "keycode_a   or\tjoycode_1_button1")
        XCTAssertEqual(entry.port, "P1_BUTTON1")
        XCTAssertEqual(entry.sequence, "KEYCODE_A OR JOYCODE_1_BUTTON1")
    }

    func testValidatedRejectsEmptyAndForeignCharacters() {
        XCTAssertThrowsError(try MAMEPortOverrides.validated(port: "", sequence: "KEYCODE_A"))
        XCTAssertThrowsError(try MAMEPortOverrides.validated(port: "P1_BUTTON1", sequence: "  "))
        XCTAssertThrowsError(try MAMEPortOverrides.validated(port: "P1 BUTTON1", sequence: "KEYCODE_A"))
        XCTAssertThrowsError(try MAMEPortOverrides.validated(port: "P1_BUTTON1", sequence: "KEYCODE_A</newseq>"))
    }

    func testInitKeepsOnlyValidEntries() {
        let overrides = MAMEPortOverrides(["p1_button1": "keycode_a", "BAD PORT": "KEYCODE_B", "P2_BUTTON1": ""])
        XCTAssertEqual(overrides.sequences, ["P1_BUTTON1": "KEYCODE_A"])
    }

    // MARK: - Codable

    func testCodesAsPlainDictionaryAndDropsInvalidEntries() throws {
        let json = Data(#"{"P1_BUTTON1":"KEYCODE_A","P2<":"KEYCODE_B"}"#.utf8)
        let decoded = try JSONDecoder().decode(MAMEPortOverrides.self, from: json)
        XCTAssertEqual(decoded.sequences, ["P1_BUTTON1": "KEYCODE_A"])

        let encoded = try JSONEncoder().encode(decoded)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: encoded), ["P1_BUTTON1": "KEYCODE_A"])
    }

    /// Per-game files written before port overrides existed decode with
    /// no ports; mappings without ports encode without the key.
    func testGameMappingDecodesLegacyJSONAndOmitsEmptyPorts() throws {
        let legacy = Data(#"{"hotd":{"lightGun":{"player1Index":3,"player2Index":4}}}"#.utf8)
        let decoded = try JSONDecoder().decode([String: MAMEGameMapping].self, from: legacy)
        let hotd = try XCTUnwrap(decoded["hotd"])
        XCTAssertEqual(hotd.lightGun, MAMEDeviceAssignment(player1Index: 3, player2Index: 4))
        XCTAssertTrue(hotd.ports.isEmpty)

        let encoded = String(decoding: try JSONEncoder().encode(hotd), as: UTF8.self)
        XCTAssertFalse(encoded.contains("ports"))
    }

    func testGameMappingRoundTripsPortsAndToleratesDamagedPorts() throws {
        var sf2 = MAMEGameMapping()
        sf2.ports = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        XCTAssertFalse(sf2.isEmpty, "ports alone make a mapping non-empty")
        let roundTripped = try JSONDecoder().decode(MAMEGameMapping.self, from: JSONEncoder().encode(sf2))
        XCTAssertEqual(roundTripped, sf2)

        let damaged = Data(#"{"gamepad":{"player1Index":1,"player2Index":2},"ports":"broken"}"#.utf8)
        let decoded = try JSONDecoder().decode(MAMEGameMapping.self, from: damaged)
        XCTAssertEqual(decoded.gamepad, MAMEDeviceAssignment(player1Index: 1, player2Index: 2))
        XCTAssertTrue(decoded.ports.isEmpty)
    }

    @MainActor
    func testGameMappingStorePersistsPorts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        var sf2 = MAMEGameMapping()
        sf2.ports = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        MAMEGameMappingStore(paths: paths).set(sf2, for: "sf2")

        XCTAssertEqual(MAMEGameMappingStore(paths: paths).mapping(for: "sf2"), sf2)
    }

    // MARK: - AppConfig

    private func plist(_ object: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
    }

    private let baseConfig: [String: Any] = [
        "emulators": [],
        "cabinetScreenIndex": 0,
        "downloadArtwork": false,
        "thumbnailSystems": [:],
    ]

    func testAppConfigWithoutPortOverridesKeyDecodesEmpty() throws {
        let config = try PropertyListDecoder().decode(AppConfig.self, from: plist(baseConfig))
        XCTAssertTrue(config.mamePortOverrides.isEmpty)
    }

    func testAppConfigRoundTripsPortOverrides() throws {
        var config = try PropertyListDecoder().decode(AppConfig.self, from: plist(baseConfig))
        config.mamePortOverrides = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        let data = try PropertyListEncoder().encode(config)
        let reloaded = try PropertyListDecoder().decode(AppConfig.self, from: data)
        XCTAssertEqual(reloaded.mamePortOverrides, config.mamePortOverrides)
    }

    func testAppConfigDamagedPortOverridesFallBackToEmpty() throws {
        var object = baseConfig
        object["mamePortOverrides"] = ["not", "a", "dictionary"]
        object["cabinetScreenIndex"] = 2
        let config = try PropertyListDecoder().decode(AppConfig.self, from: plist(object))
        XCTAssertTrue(config.mamePortOverrides.isEmpty)
        XCTAssertEqual(config.cabinetScreenIndex, 2, "one damaged key must not reset the rest")
    }

    func testPortOverrideChangeNeedsMAMERelaunchSettings() throws {
        let previous = try PropertyListDecoder().decode(AppConfig.self, from: plist(baseConfig))
        var next = previous
        next.mamePortOverrides = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        XCTAssertTrue(AppConfigChanges.mameLaunchSettingsChanged(previous, next))
    }

    // MARK: - Resolver

    func testGlobalPortOverridesApplyTheCtrlrFileToEveryGame() {
        let dialGame = GameDefinition(
            shortName: "arkanoid",
            title: "Arkanoid",
            year: nil,
            publisher: nil,
            systemKey: "mame:arcade",
            systemTitle: "Arcade",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: "/tmp/arkanoid.zip"),
            consoleKey: "arcade",
            controls: ["dial"],
            buttons: 1
        )
        XCTAssertFalse(MAMEMappingResolver.applies(to: dialGame, override: nil))
        XCTAssertTrue(MAMEMappingResolver.applies(
            to: dialGame,
            override: nil,
            globalPorts: MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        ))
        var ports = MAMEGameMapping()
        ports.ports = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        XCTAssertTrue(MAMEMappingResolver.applies(to: dialGame, override: ports))
    }

    // MARK: - Editor rows

    func testRowsIgnoreBlankRowsAndBuildOverrides() throws {
        var rows = MAMEPortOverrideRows(MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"]))
        let index = rows.addRow()
        XCTAssertEqual(try rows.overrides().sequences, ["P1_BUTTON1": "KEYCODE_A"], "a fresh blank row is ignored")
        rows.setPort("p2_button1", at: index)
        rows.setSequence("keycode_s", at: index)
        XCTAssertEqual(try rows.overrides().sequences, ["P1_BUTTON1": "KEYCODE_A", "P2_BUTTON1": "KEYCODE_S"])
        rows.removeRow(at: 0)
        XCTAssertEqual(try rows.overrides().sequences, ["P2_BUTTON1": "KEYCODE_S"])
    }

    func testRowsRejectIncompleteAndDuplicateRows() {
        var rows = MAMEPortOverrideRows()
        let first = rows.addRow()
        rows.setPort("P1_BUTTON1", at: first)
        XCTAssertThrowsError(try rows.overrides(), "a port without a sequence cannot be stored")
        rows.setSequence("KEYCODE_A", at: first)
        let second = rows.addRow()
        rows.setPort("p1_button1", at: second)
        rows.setSequence("KEYCODE_B", at: second)
        XCTAssertThrowsError(try rows.overrides(), "one row per port")
    }

    // MARK: - Preferences

    func testPreferencesBuilderStoresValidatedGlobalPorts() throws {
        let saved = try PropertyListDecoder().decode(AppConfig.self, from: plist(baseConfig))
        var rows = MAMEPortOverrideRows()
        let index = rows.addRow()
        rows.setPort("p1_button1", at: index)
        rows.setSequence("keycode_a", at: index)
        var draft = draft(for: saved)
        draft.controllers.mamePorts = rows

        let built = try PreferencesConfigBuilder.build(saved: saved, draft: draft)
        XCTAssertEqual(built.mamePortOverrides.sequences, ["P1_BUTTON1": "KEYCODE_A"])

        rows.setSequence("", at: index)
        draft.controllers.mamePorts = rows
        XCTAssertThrowsError(try PreferencesConfigBuilder.build(saved: saved, draft: draft))
    }

    func testPreferencesBuilderKeepsSavedPortsWithoutRows() throws {
        var saved = try PropertyListDecoder().decode(AppConfig.self, from: plist(baseConfig))
        saved.mamePortOverrides = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        let built = try PreferencesConfigBuilder.build(saved: saved, draft: draft(for: saved))
        XCTAssertEqual(built.mamePortOverrides, saved.mamePortOverrides)
    }

    private func draft(for config: AppConfig) -> PreferencesConfigBuilder.Draft {
        PreferencesConfigBuilder.Draft(
            emulators: config.emulators,
            directories: DirectoriesDraft(
                supportPath: config.paths.supportDirectory.path,
                cachePath: config.paths.cacheDirectory.path
            ),
            features: FeaturesDraft(
                recoilEnabled: false,
                recoilHost: "127.0.0.1",
                recoilPort: "8000",
                sindenEnabled: false,
                sindenThickness: "0.02",
                cabinetScreen: "0",
                downloadArtwork: config.downloadArtwork,
                pinSystemCursor: config.pinSystemCursor,
                gunDaemonEnabled: config.gunDaemonEnabled,
                gunCursorEnabled: config.gunCursorEnabled,
                gameTileCaptions: config.gameTileCaptions,
                mameMappings: MAMEMappingDraft(pairs: [:])
            ),
            controllers: ControllersDraft(
                mameMappings: MAMEMappingDraft(pairs: [:]),
                reaperBindings: config.reaperBindings
            )
        )
    }

    // MARK: - Summaries

    func testSummariesDescribeOverrides() {
        XCTAssertEqual(
            GameInfoPortOverrides.summary(MAMEPortOverrides(["P2_BUTTON1": "KEYCODE_S", "P1_BUTTON1": "KEYCODE_A"])),
            "2 ports overridden: P1_BUTTON1, P2_BUTTON1"
        )
        var hotd = MAMEGameMapping()
        hotd.lightGun = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)
        hotd.ports = MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A"])
        XCTAssertEqual(
            PerGameControlsSummary.lines(for: ["hotd": hotd, "empty": MAMEGameMapping()]),
            ["hotd: \(ControllerKind.lightGun.label) devices 3 / 4; ports P1_BUTTON1"]
        )
    }
}
