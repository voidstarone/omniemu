import XCTest
@testable import OmniEmu

final class AppConfigTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    // MARK: - Fixtures

    /// Builds a temp support/cache pair and removes it when `body` returns.
    private func withTempPaths(_ body: (AppPaths) throws -> Void) throws {
        let root = fs.temporaryDirectory
            .appendingPathComponent("OmniEmuTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fs.removeItem(at: root) }
        let support = root.appendingPathComponent("Support", isDirectory: true)
        let cache = root.appendingPathComponent("Cache", isDirectory: true)
        try fs.createDirectory(at: support, withIntermediateDirectories: true)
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
        try fs.writeData(data, to: paths.supportDirectory.appendingPathComponent("config.plist"), options: [])
    }

    private func writeLegacyJSONConfig(_ object: [String: Any], to paths: AppPaths) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try fs.writeData(data, to: paths.supportDirectory.appendingPathComponent("config.json"), options: [])
    }

    // MARK: - Tests

    func testConfigWithoutPathsKeyLoadsWithDefaultPaths() throws {
        try withTempPaths { fixture in
            try writeConfig(config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")]), to: fixture)

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

            XCTAssertEqual(loaded.paths, fixture)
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

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })
            XCTAssertEqual(loaded.paths.supportDirectory.path, customSupport.path)
            XCTAssertEqual(loaded.paths.cacheDirectory.path, customCache.path)
            XCTAssertTrue(loaded.paths.supportDirectory.isFileURL, "plain path must decode as a file URL")
            XCTAssertTrue(loaded.paths.cacheDirectory.isFileURL)
        }
    }

    func testCustomPathsLoadAndSaveKeepsConfigAtBootstrapLocation() throws {
        try withTempPaths { fixture in
            let customSupport = fixture.supportDirectory.appendingPathComponent("relocated", isDirectory: true)
            let customCache = fixture.supportDirectory.appendingPathComponent("cache", isDirectory: true)
            var json = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
            json["paths"] = [
                "supportDirectory": customSupport.absoluteString,
                "cacheDirectory": customCache.absoluteString,
            ]
            try writeConfig(json, to: fixture)

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })
            XCTAssertEqual(loaded.paths.supportDirectory.path, customSupport.path)
            XCTAssertEqual(loaded.paths.cacheDirectory.path, customCache.path)
            XCTAssertEqual(
                loaded.paths.downloadedArtworkDirectory.path,
                customSupport.appendingPathComponent("artwork", isDirectory: true).path
            )
            XCTAssertEqual(loaded.configDirectory.path, fixture.supportDirectory.path)

            try loaded.save(fs: fs)

            XCTAssertFalse(
                fs.fileExists(atPath: customSupport.appendingPathComponent("config.plist").path),
                "config.plist must stay at the bootstrap location, not follow the relocated support directory"
            )
            let savedURL = fixture.supportDirectory.appendingPathComponent("config.plist")
            let roundTrip = try PropertyListDecoder.forConfig().decode(AppConfig.self, from: fs.readData(from: savedURL))
            XCTAssertEqual(roundTrip.paths.supportDirectory.path, customSupport.path)
            XCTAssertEqual(roundTrip.paths.cacheDirectory.path, customCache.path)
            XCTAssertEqual(roundTrip.emulators.map(\.id), ["pcsx2"])
        }
    }

    /// Regression: relocating the support directory used to move the saved
    /// config.plist with it, so the next launch (which only knows the
    /// bootstrap location) read the stale file and lost every change.
    func testRelocatingSupportDirectorySurvivesReload() throws {
        try withTempPaths { fixture in
            var json = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
            json["paths"] = [
                "supportDirectory": fixture.supportDirectory.path,
                "cacheDirectory": fixture.cacheDirectory.path,
            ]
            try writeConfig(json, to: fixture)
            let relocated = fixture.supportDirectory
                .deletingLastPathComponent()
                .appendingPathComponent("Relocated", isDirectory: true)

            var loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })
            loaded.paths.supportDirectory = relocated
            loaded.cabinetScreenIndex = 2
            try loaded.save(fs: fs)

            let reloaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })
            XCTAssertEqual(reloaded.paths.supportDirectory.path, relocated.path)
            XCTAssertEqual(reloaded.cabinetScreenIndex, 2)
            XCTAssertEqual(reloaded.configDirectory.path, fixture.supportDirectory.path)
            XCTAssertFalse(fs.fileExists(atPath: relocated.appendingPathComponent("config.plist").path))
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
            var loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })
            loaded.gunCalibration = calibration
            try loaded.save(fs: fs)

            let reloaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })
            XCTAssertEqual(reloaded.gunCalibration, calibration, "per-gun aim calibration must survive a save/load round trip")
        }
    }

    func testTildeExecutableIsExpandedAndEntrySurvivesLoad() throws {
        try withTempPaths { fixture in
            try writeConfig(
                config(emulators: [emulator(id: "pcsx2", executable: "~/omniemu-missing-pcsx2")]),
                to: fixture
            )

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

            XCTAssertEqual(loaded.emulators.count, 1, "an unavailable executable must not delete the emulator")
            let executable = try XCTUnwrap(loaded.emulators.first?.executable)
            XCTAssertEqual(executable, ("~/omniemu-missing-pcsx2" as NSString).expandingTildeInPath)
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

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

            let migratedMAME = try XCTUnwrap(loaded.emulators.first { $0.id == "mame" })
            XCTAssertEqual(migratedMAME.extraArgs, ["-keep", "-artwork_crop", "-fallback_artwork", "omniemu-fallback"])
            XCTAssertEqual(migratedMAME.lightgunExtraArgs, ["-lightgun"])

            let untouchedPCSX2 = try XCTUnwrap(loaded.emulators.first { $0.id == "pcsx2" })
            XCTAssertEqual(untouchedPCSX2.extraArgs, ["-fullscreen"], "migrations are keyed by emulator id")
            XCTAssertEqual(untouchedPCSX2.lightgunExtraArgs, [])

            // The migrated arguments are persisted to the configured directory.
            let persisted = try PropertyListDecoder.forConfig().decode(
                AppConfig.self,
                from: fs.readData(from: fixture.supportDirectory.appendingPathComponent("config.plist"))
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

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

            XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"])
            let plistURL = fixture.supportDirectory.appendingPathComponent("config.plist")
            XCTAssertTrue(
                fs.fileExists(atPath: plistURL.path),
                "legacy JSON must be migrated to a plist"
            )
            XCTAssertFalse(
                fs.fileExists(atPath: fixture.supportDirectory.appendingPathComponent("config.json").path),
                "the legacy JSON file must be removed after migration"
            )
            let roundTrip = try PropertyListDecoder.forConfig().decode(AppConfig.self, from: fs.readData(from: plistURL))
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

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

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

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

            XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"], "an entry without an id must be dropped")
        }
    }

    func testDetectedEmulatorsAreAppendedWhenMissing() throws {
        try withTempPaths { fixture in
            var json = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
            // Load persists when detection adds entries; point the config's
            // paths at the fixture so saving never touches the real
            // ~/Library/Application Support/OmniEmu/config.json.
            json["paths"] = [
                "supportDirectory": fixture.supportDirectory.absoluteString,
                "cacheDirectory": fixture.cacheDirectory.absoluteString,
            ]
            try writeConfig(json, to: fixture)

            let duck = EmulatorConfig(id: "duckstation", displayName: "DuckStation", executable: "/fake/duckstation-qt")
            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [duck] })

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
            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [duck] })

            XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"], "a removed emulator must stay removed")
            XCTAssertEqual(loaded.disabledEmulatorIDs, ["duckstation"])
        }
    }

    func testLegacyConfigDecodesWithoutDisabledEmulatorIDs() throws {
        try withTempPaths { fixture in
            try writeConfig(config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")]), to: fixture)

            let loaded = AppConfig.load(fs: fs, paths: fixture, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

            XCTAssertEqual(loaded.disabledEmulatorIDs, [])
        }
    }

    // MARK: - In-memory filesystem tests

    /// In-memory FileSystem that, unlike the shared FakeFS, throws when a
    /// missing file is read and can be told to fail writes by file name.
    private final class InMemoryFS: FileSystem, @unchecked Sendable {
        var files: [String: Data] = [:]
        var failingWriteNames: Set<String> = []

        func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
            isDirectory?.pointee = false
            return files[path] != nil
        }

        func isExecutableFile(atPath path: String) -> Bool { false }

        func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] { [] }

        func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {}

        func removeItem(at url: URL) throws {
            guard files.removeValue(forKey: url.path) != nil else { throw CocoaError(.fileNoSuchFile) }
        }

        func readData(from url: URL) throws -> Data {
            guard let data = files[url.path] else { throw CocoaError(.fileReadNoSuchFile) }
            return data
        }

        func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {
            if failingWriteNames.contains(url.lastPathComponent) {
                throw CocoaError(.fileWriteNoPermission)
            }
            files[url.path] = data
        }
    }

    private let memoryPaths = AppPaths(
        supportDirectory: URL(fileURLWithPath: "/memfs/Support", isDirectory: true),
        cacheDirectory: URL(fileURLWithPath: "/memfs/Cache", isDirectory: true)
    )

    private func plistData(_ object: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
    }

    func testLegacyJSONIsKeptWhenMigratedSaveFails() throws {
        let fs = InMemoryFS()
        let legacyPath = "/memfs/Support/config.json"
        fs.files[legacyPath] = try JSONSerialization.data(
            withJSONObject: config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
        )
        fs.failingWriteNames = ["config.plist"]

        let loaded = AppConfig.load(fs: fs, paths: memoryPaths, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

        XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"], "the migrated settings still drive this session")
        XCTAssertNotNil(fs.files[legacyPath], "the legacy file is the only persisted copy and must survive a failed save")
        XCTAssertNil(fs.files["/memfs/Support/config.plist"])
    }

    func testLegacyJSONIsRemovedAfterSuccessfulMigratedSave() throws {
        let fs = InMemoryFS()
        let legacyPath = "/memfs/Support/config.json"
        fs.files[legacyPath] = try JSONSerialization.data(
            withJSONObject: config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
        )

        _ = AppConfig.load(fs: fs, paths: memoryPaths, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

        XCTAssertNil(fs.files[legacyPath])
        XCTAssertNotNil(fs.files["/memfs/Support/config.plist"])
    }

    func testMistypedScalarFallsBackToDefaultWithoutResettingConfig() throws {
        let fs = InMemoryFS()
        var object = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
        object["cabinetScreenIndex"] = "not a number"
        object["downloadArtwork"] = "maybe"
        object["gunCalibration"] = "broken"
        object["disabledEmulatorIDs"] = ["duckstation"]
        fs.files["/memfs/Support/config.plist"] = try plistData(object)

        let loaded = AppConfig.load(fs: fs, paths: memoryPaths, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

        XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"], "one damaged key must not reset the whole config")
        XCTAssertEqual(loaded.disabledEmulatorIDs, ["duckstation"])
        XCTAssertEqual(loaded.cabinetScreenIndex, 0)
        XCTAssertTrue(loaded.downloadArtwork)
        XCTAssertNil(loaded.gunCalibration)
        XCTAssertFalse(
            fs.files.keys.contains { $0.contains(".corrupt-") },
            "a config with one damaged key must not be quarantined"
        )
    }

    func testPartialSindenAndCalibrationSectionsDecodeWithDefaults() throws {
        let fs = InMemoryFS()
        var object = config(emulators: [emulator(id: "pcsx2", executable: "/nonexistent/pcsx2")])
        object["sindenBorder"] = ["enabled": false]
        object["gunCalibration"] = ["1": ["xMin": 100.0, "xMax": 4000.0, "fitted": true]]
        fs.files["/memfs/Support/config.plist"] = try plistData(object)

        let loaded = AppConfig.load(fs: fs, paths: memoryPaths, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

        XCTAssertEqual(loaded.emulators.map(\.id), ["pcsx2"])
        let sinden = try XCTUnwrap(loaded.sindenBorder, "a partial section must not be discarded")
        XCTAssertFalse(sinden.enabled)
        XCTAssertEqual(sinden.borderThickness, SindenBorderConfig().borderThickness)
        XCTAssertEqual(
            loaded.gunCalibration,
            [1: GunCalibrationConfig(xMin: 100, xMax: 4000, yMin: 0, yMax: 4095, fitted: true)]
        )
    }

    func testFirstRunDefaultsUseInjectedDetectors() {
        let fs = InMemoryFS()
        let mame = EmulatorConfig(id: "mame", displayName: "MAME", executable: "/fake/mame")
        let duck = EmulatorConfig(id: "duckstation", displayName: "DuckStation", executable: "/fake/duckstation-qt")

        let loaded = AppConfig.load(fs: fs, paths: memoryPaths, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [mame, duck] })

        XCTAssertEqual(loaded.emulators.map(\.id), ["mame", "duckstation"], "defaults must come from the injected detectors")
        XCTAssertFalse(loaded.setupCompleted)
        XCTAssertNotNil(fs.files["/memfs/Support/config.plist"], "fresh defaults are written to the load location")
    }

    func testMakeDefaultUsesInjectedDetectors() {
        let mame = EmulatorConfig(id: "mame", displayName: "MAME", executable: "/fake/mame")

        let defaults = AppConfig.makeDefault(
            fs: InMemoryFS(),
            paths: memoryPaths,
            detectEmulators: { _ in [mame] }
        )

        XCTAssertEqual(defaults.emulators.map(\.id), ["mame"])
        XCTAssertEqual(defaults.configDirectory.path, memoryPaths.supportDirectory.path)
    }
}
