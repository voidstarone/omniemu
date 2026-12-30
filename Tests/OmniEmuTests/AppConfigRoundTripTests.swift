import XCTest
@testable import OmniEmu

/// Guards against a field being added to `AppConfig` without its decode,
/// encode or `finalized` carry-through: the test enumerates every stored
/// property by reflection, so a new one fails here until it is covered.
final class AppConfigRoundTripTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    /// Properties that are deliberately not part of the plist.
    private let notPersisted: Set<String> = ["configDirectory"]
    /// Written only while the layered `mameMappings` is absent.
    private let legacyOnly: Set<String> = ["gunMAME"]

    private func populated(withLegacyGuns: Bool) -> AppConfig {
        var config = AppConfig(
            emulators: [EmulatorConfig(
                id: "mame", displayName: "MAME", executable: "/opt/mame",
                mediaDirectories: [MediaDirectoryConfig(path: "/roms", group: "Arcade")],
                artworkDirectories: ["/art"], extraArgs: ["-x"], lightgunExtraArgs: ["-y"]
            )],
            disabledEmulatorIDs: ["rpcs3"],
            platforms: [PlatformConfig(key: "arcade", gameDirectories: ["/sets"], artworkDirectories: ["/snap"])],
            consoleEmulators: ["psx": "libretro"],
            setupCompleted: false,
            cabinetScreenIndex: 2,
            downloadArtwork: false,
            pinSystemCursor: false,
            gunDaemonEnabled: true,
            gunCursorEnabled: true,
            hiddenControlChoiceIDs: ["gamepad"],
            appearanceMode: .light,
            launchesGamesDirectly: true,
            showsBoxesIn3D: false,
            hiddenSidebarFilterIDs: ["decade"],
            consoleNameRegion: .japan,
            coinPrice: CoinPriceChoice(amount: Decimal(string: "0.35"), currency: "GBP"),
            features: {
                var choices = FeatureChoices()
                choices.set(.cabinetMode, isOn: true)
                return choices
            }(),
            localGames: LocalGameSettings(copiesAll: true, retention: .upTo50GB),
            thumbnailSystems: ["mame:gb": "Nintendo - Game Boy"],
            recoil: RecoilConfig(enabled: false, host: "10.0.0.2", port: 9001,
                                 gunSlots: [RecoilGunSlotConfig(serialPath: "/dev/cu.x", driver: "rs3-reaper")],
                                 gunSerialPaths: [], screenMode: "4:3"),
            sindenBorder: SindenBorderConfig(enabled: false, borderThickness: 0.04, manualEnabled: true),
            gunMAME: nil,
            mameMappings: MAMEMappingConfig(
                lightGun: MAMEDeviceAssignment(player1Index: 5, player2Index: 6)
            ),
            mamePortOverrides: MAMEPortOverrides(["P1_BUTTON1": "KEYCODE_A OR GUNCODE_1_BUTTON1"]),
            gunCalibration: [1: GunCalibrationConfig(xMin: 10, xMax: 4000, yMin: 20, yMax: 3000, fitted: true)],
            paths: AppPaths(supportDirectory: URL(fileURLWithPath: "/s"), cacheDirectory: URL(fileURLWithPath: "/c")),
            configDirectory: URL(fileURLWithPath: "/bootstrap")
        )
        if withLegacyGuns {
            config.mameMappings = nil
            config.gunMAME = GunMAMEConfig(player1MouseIndex: 9, player2MouseIndex: 10)
        }
        return config
    }

    private func plist(_ config: AppConfig) throws -> [String: Any] {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        let data = try encoder.encode(config)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func propertyNames(_ config: AppConfig) -> Set<String> {
        Set(Mirror(reflecting: config).children.compactMap(\.label))
    }

    func testEveryPropertyIsEncodedAndSurvivesARoundTrip() throws {
        let original = populated(withLegacyGuns: false)
        let encoded = try plist(original)
        let expectedKeys = propertyNames(original).subtracting(notPersisted).subtracting(legacyOnly)
        XCTAssertEqual(Set(encoded.keys), expectedKeys, "every persisted property needs a coding key, an encode and a decode")

        let decoded = try PropertyListDecoder.forConfig().decode(AppConfig.self, from: PropertyListEncoder().encode(original))
        XCTAssertEqual(try plist(decoded) as NSDictionary, encoded as NSDictionary)
    }

    func testLegacyGunKeySurvivesWhileLayeredMappingIsAbsent() throws {
        let original = populated(withLegacyGuns: true)
        let encoded = try plist(original)
        XCTAssertNotNil(encoded["gunMAME"])
        let decoded = try PropertyListDecoder.forConfig().decode(AppConfig.self, from: PropertyListEncoder().encode(original))
        XCTAssertEqual(decoded.gunMAME, original.gunMAME)
    }

    func testLoadKeepsEveryFieldItDoesNotMigrate() throws {
        let root = fs.temporaryDirectory
            .appendingPathComponent("OmniEmuRoundTrip-\(UUID().uuidString)", isDirectory: true)
        defer { try? fs.removeItem(at: root) }
        let bootstrap = AppPaths(supportDirectory: root.appendingPathComponent("Support"), cacheDirectory: root.appendingPathComponent("Cache"))
        var original = populated(withLegacyGuns: false)
        original.configDirectory = bootstrap.supportDirectory
        try original.save(fs: fs)

        let loaded = AppConfig.load(fs: fs, paths: bootstrap, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [] })

        // The "mame" entry is migrated on load (artwork args added); every
        // other field must come through `finalized` untouched.
        var expected = try plist(original)
        var actual = try plist(loaded)
        expected["emulators"] = nil
        actual["emulators"] = nil
        XCTAssertEqual(actual as NSDictionary, expected as NSDictionary)
        XCTAssertEqual(loaded.configDirectory, bootstrap.supportDirectory)
        XCTAssertTrue(loaded.emulators.first?.extraArgs.contains("-artwork_crop") ?? false)
    }
}
