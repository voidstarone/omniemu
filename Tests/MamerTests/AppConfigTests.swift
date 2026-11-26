import XCTest
@testable import mamer

final class AppConfigTests: XCTestCase {
    // MARK: - Fixtures

    /// Builds a temp support/cache pair and removes it when `body` returns.
    private func withTempPaths(_ body: (AppPaths) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MamerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Support", isDirectory: true)
        let cache = root.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try body(AppPaths(supportDirectory: support, cacheDirectory: cache))
    }

    private func emulator(
        id: String,
        executable: String,
        extraArgs: [String] = [],
        lightgunExtraArgs: [String] = []
    ) -> [String: Any] {
        [
            "id": id,
            "displayName": id.uppercased(),
            "executable": executable,
            "mediaDirectories": [],
            "artworkDirectories": [],
            "extraArgs": extraArgs,
            "lightgunExtraArgs": lightgunExtraArgs,
        ]
    }

    /// A legacy config object with no `paths` key.
    private func config(emulators: [[String: Any]]) -> [String: Any] {
        [
            "emulators": emulators,
            "cabinetScreenIndex": 0,
            "downloadArtwork": false,
            "thumbnailSystems": [:],
        ]
    }

    private func writeConfig(_ object: [String: Any], to paths: AppPaths) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        try data.write(to: paths.supportDirectory.appendingPathComponent("config.plist"))
    }

    private func writeLegacyJSONConfig(_ object: [String: Any], to paths: AppPaths) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: paths.supportDirectory.appendingPathComponent("config.json"))
    }

    // MARK: - Tests

    func testConfigWithoutPathsKeyLoadsWithDefaultPaths() throws {
        try withTempPaths { fixture in
            try writeConfig(config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")]), to: fixture)

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })

            XCTAssertEqual(loaded.paths, AppPaths.defaultPaths())
            XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"])
            // A nil recoil/sindenBorder means disabled and must stay nil.
            XCTAssertNil(loaded.recoil)
            XCTAssertNil(loaded.sindenBorder)
        }
    }

    func testPathsSavedAsPlainPathStringsDecodeToFileURLs() throws {
        try withTempPaths { fixture in
            let customSupport = fixture.supportDirectory.appendingPathComponent("relocated", isDirectory: true)
            let customCache = fixture.supportDirectory.appendingPathComponent("cache", isDirectory: true)
            var json = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
            // The app's encoder persists paths as plain path strings, not
            // file:// URLs; decoding must not produce scheme-less URLs that
            // Foundation refuses to read or write.
            json["paths"] = [
                "supportDirectory": customSupport.path,
                "cacheDirectory": customCache.path,
            ]
            try writeConfig(json, to: fixture)

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })
            XCTAssertEqual(loaded.paths.supportDirectory.path, customSupport.path)
            XCTAssertEqual(loaded.paths.cacheDirectory.path, customCache.path)
            XCTAssertTrue(loaded.paths.supportDirectory.isFileURL, "plain path must decode as a file URL")
            XCTAssertTrue(loaded.paths.cacheDirectory.isFileURL)
        }
    }

    func testCustomPathsLoadAndSaveWritesToCustomSupportDirectory() throws {        try withTempPaths { fixture in
            let customSupport = fixture.supportDirectory.appendingPathComponent("relocated", isDirectory: true)
            let customCache = fixture.supportDirectory.appendingPathComponent("cache", isDirectory: true)
            var json = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
            json["paths"] = [
                "supportDirectory": customSupport.absoluteString,
                "cacheDirectory": customCache.absoluteString,
            ]
            try writeConfig(json, to: fixture)

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })
            XCTAssertEqual(loaded.paths.supportDirectory.path, customSupport.path)
            XCTAssertEqual(loaded.paths.cacheDirectory.path, customCache.path)
            XCTAssertEqual(
                loaded.paths.downloadedArtworkDirectory.path,
                customSupport.appendingPathComponent("artwork", isDirectory: true).path
            )

            try loaded.save()

            let savedURL = customSupport.appendingPathComponent("config.plist")
            XCTAssertTrue(FileManager.default.fileExists(atPath: savedURL.path))
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: fixture.supportDirectory.appendingPathComponent("config.plist").path),
                "save must write to the configured support directory, not the source location"
            )
            let roundTrip = try PropertyListDecoder().decode(AppConfig.self, from: Data(contentsOf: savedURL))
            XCTAssertEqual(roundTrip.paths.supportDirectory.path, customSupport.path)
            XCTAssertEqual(roundTrip.paths.cacheDirectory.path, customCache.path)
            XCTAssertEqual(roundTrip.emulators.map(\.id), ["pcsx2"])
        }
    }

    func testGunCalibrationRoundTripsThroughSaveAndLoad() throws {
        try withTempPaths { fixture in
            var json = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
            json["paths"] = [
                "supportDirectory": fixture.supportDirectory.absoluteString,
                "cacheDirectory": fixture.cacheDirectory.absoluteString,
            ]
            try writeConfig(json, to: fixture)
            let calibration: [Int: GunCalibrationConfig] = [
                1: GunCalibrationConfig(xMin: 196, xMax: 4026, yMin: 436, yMax: 3070),
                2: GunCalibrationConfig(xMin: 120, xMax: 3990, yMin: 500, yMax: 3000),
            ]
            var loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })
            loaded.gunCalibration = calibration
            try loaded.save()

            let reloaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })
            XCTAssertEqual(reloaded.gunCalibration, calibration, "per-gun aim calibration must survive a save/load round trip")
        }
    }

    func testTildeExecutableIsExpandedAndEntrySurvivesLoad() throws {
        try withTempPaths { fixture in
            try writeConfig(
                config(emulators: [emulator(id: "pcsx2", executable: "~/mamer-missing-pcsx2")]),
                to: fixture
            )

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })

            XCTAssertEqual(loaded.emulators.count, 1, "an unavailable executable must not delete the emulator")
            let executable = try XCTUnwrap(loaded.emulators.first?.executable)
            XCTAssertEqual(executable, ("~/mamer-missing-pcsx2" as NSString).expandingTildeInPath)
            XCTAssertFalse(executable.contains("~"), "tilde must be expanded")
        }
    }

    func testMAMEMigrationProducesExpectedArgumentsAndLeavesOtherEmulatorsAlone() throws {
        try withTempPaths { fixture in
            let mame = emulator(
                id: "mame",
                executable: "/nonexistent/mame",
                extraArgs: ["-fullscreen", "-keep"],
                lightgunExtraArgs: ["-fullscreen", "-lightgun"]
            )
            let pcsx2 = emulator(
                id: "pcsx2",
                executable: "/nonexistent/pcsx2",
                extraArgs: ["-fullscreen"]
            )
            var json = config(emulators: [mame, pcsx2])
            json["paths"] = [
                "supportDirectory": fixture.supportDirectory.absoluteString,
                "cacheDirectory": fixture.cacheDirectory.absoluteString,
            ]
            try writeConfig(json, to: fixture)

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })

            let migratedMAME = try XCTUnwrap(loaded.emulators.first { $0.id == "mame" })
            XCTAssertEqual(migratedMAME.extraArgs, ["-keep", "-artwork_crop", "-fallback_artwork", "mamer-fallback"])
            XCTAssertEqual(migratedMAME.lightgunExtraArgs, ["-lightgun"])

            let untouchedPCSX2 = try XCTUnwrap(loaded.emulators.first { $0.id == "pcsx2" })
            XCTAssertEqual(untouchedPCSX2.extraArgs, ["-fullscreen"], "migrations are keyed by emulator id")
            XCTAssertEqual(untouchedPCSX2.lightgunExtraArgs, [])

            // The migrated arguments are persisted to the configured directory.
            let persisted = try PropertyListDecoder().decode(
                AppConfig.self,
                from: Data(contentsOf: fixture.supportDirectory.appendingPathComponent("config.plist"))
            )
            let persistedMAME = try XCTUnwrap(persisted.emulators.first { $0.id == "mame" })
            XCTAssertEqual(persistedMAME.extraArgs, migratedMAME.extraArgs)
            XCTAssertEqual(persistedMAME.lightgunExtraArgs, migratedMAME.lightgunExtraArgs)
        }
    }

    // MARK: - Auto-detection

    func testLegacyJSONConfigMigratesToPlistAndRemovesJSON() throws {
        try withTempPaths { fixture in
            try writeLegacyJSONConfig(
                config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")]),
                to: fixture
            )

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })

            XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"])
            let plistURL = fixture.supportDirectory.appendingPathComponent("config.plist")
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: plistURL.path),
                "legacy JSON must be migrated to a plist"
            )
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: fixture.supportDirectory.appendingPathComponent("config.json").path),
                "the legacy JSON file must be removed after migration"
            )
            let roundTrip = try PropertyListDecoder().decode(AppConfig.self, from: Data(contentsOf: plistURL))
            XCTAssertEqual(roundTrip.emulators.first?.executable, "/nonexistent/pcsx2")
        }
    }

    func testLoadToleratesDamagedEntriesAndMissingTopLevelKeys() throws {
        try withTempPaths { fixture in
            // A hand-edited config: an emulator with only an id, and no
            // top-level keys beyond emulators. Self-repair fills defaults
            // instead of failing the whole config.
            let minimal: [String: Any] = [
                "emulators": [["id": "pcsx2"]],
            ]
            try writeConfig(minimal, to: fixture)

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })

            XCTAssertEqual(loaded.cabinetScreenIndex, 0)
            XCTAssertTrue(loaded.downloadArtwork)
            XCTAssertEqual(loaded.thumbnailSystems, [:])
            XCTAssertEqual(loaded.disabledEmulatorIDs, [])
            let pcsx2 = try XCTUnwrap(loaded.emulators.first { $0.id == "pcsx2" })
            XCTAssertEqual(pcsx2.displayName, "pcsx2", "displayName falls back to the id")
            XCTAssertEqual(pcsx2.executable, "", "missing executable is kept and flagged, not fatal")
            XCTAssertEqual(pcsx2.mediaDirectories, [])
        }
    }

    func testLoadDropsEntriesWithoutBackendId() throws {
        try withTempPaths { fixture in
            let damaged: [String: Any] = [
                "emulators": [
                    ["id": "pcsx2", "displayName": "PCSX2", "executable": "/nonexistent/pcsx2"],
                    ["displayName": "No ID"],
                ],
                // Dropping the damaged entry persists the repair; point the
                // paths at the fixture so that save never touches the real
                // support directory.
                "paths": [
                    "supportDirectory": fixture.supportDirectory.absoluteString,
                    "cacheDirectory": fixture.cacheDirectory.absoluteString,
                ],
            ]
            try writeConfig(damaged, to: fixture)

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })

            XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"], "an entry without an id must be dropped")
        }
    }

    func testDetectedEmulatorsAreAppendedWhenMissing() throws {
        try withTempPaths { fixture in
            var json = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
            // Load persists when detection adds entries; point the config's
            // paths at the fixture so saving never touches the real
            // ~/Library/Application Support/Mamer/config.json.
            json["paths"] = [
                "supportDirectory": fixture.supportDirectory.absoluteString,
                "cacheDirectory": fixture.cacheDirectory.absoluteString,
            ]
            try writeConfig(json, to: fixture)

            let duck = EmulatorConfig(id: "duckstation", displayName: "DuckStation", executable: "/fake/duckstation-qt")
            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [duck] }, detectMAME: { _ in nil })

            XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2", "duckstation"])
            XCTAssertEqual(
                loaded.paths.supportDirectory.path,
                fixture.supportDirectory.path,
                "load must not fall back to the real support directory"
            )
        }
    }

    func testDisabledEmulatorsAreNotResurrectedByDetection() throws {
        try withTempPaths { fixture in
            var json = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
            json["disabledEmulatorIDs"] = ["duckstation"]
            try writeConfig(json, to: fixture)

            let duck = EmulatorConfig(id: "duckstation", displayName: "DuckStation", executable: "/fake/duckstation-qt")
            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [duck] }, detectMAME: { _ in nil })

            XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"], "a removed emulator must stay removed")
            XCTAssertEqual(loaded.disabledEmulatorIDs, ["duckstation"])
        }
    }

    func testLegacyConfigDecodesWithoutDisabledEmulatorIDs() throws {
        try withTempPaths { fixture in
            try writeConfig(config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")]), to: fixture)

            let loaded = AppConfig.load(paths: fixture, detectEmulators: { _ in [] }, detectMAME: { _ in nil })

            XCTAssertEqual(loaded.disabledEmulatorIDs, [])
        }
    }
}
