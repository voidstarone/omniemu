import XCTest
@testable import OmniEmu

final class AppConfigChangesTests: XCTestCase {
    private func config() -> AppConfig {
        var config = AppConfig(
            emulators: [
                EmulatorConfig(
                    id: "mame",
                    displayName: "MAME",
                    executable: "/apps/mame",
                    mediaDirectories: [MediaDirectoryConfig(path: "/Volumes/games/roms")],
                    artworkDirectories: ["/Volumes/games/art"]
                ),
            ],
            disabledEmulatorIDs: [],
            cabinetScreenIndex: 0,
            downloadArtwork: false,
            thumbnailSystems: [:],
            recoil: nil,
            sindenBorder: nil,
            paths: AppPaths(
                supportDirectory: URL(fileURLWithPath: "/tmp/support"),
                cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
            ),
            configDirectory: URL(fileURLWithPath: "/tmp/support")
        )
        config.features.set(.lightGuns, isOn: true)
        config.features.set(.sinden, isOn: true)
        return config
    }

    // MARK: - Same settings

    func testMatchesComparesWhatIsStored() {
        XCTAssertTrue(AppConfigChanges.matches(config(), config()))
        var next = config()
        next.gameTileCaptions.showYear.toggle()
        XCTAssertFalse(AppConfigChanges.matches(config(), next))
        next = config()
        next.paths.cacheDirectory = URL(fileURLWithPath: "/tmp/elsewhere")
        XCTAssertFalse(AppConfigChanges.matches(config(), next))
    }

    // MARK: - Game sources

    func testArgumentsAndNamesRebuildTheProvidersWithoutARescan() {
        var next = config()
        next.emulators[0].extraArgs = ["-window"]
        next.emulators[0].displayName = "My MAME"

        XCTAssertTrue(AppConfigChanges.gameSourcesChanged(config(), next))
        XCTAssertFalse(LibraryRescanPolicy.shouldRescan(previous: config(), next: next))
    }

    func testCopyingGamesRebuildsNothing() {
        var off = config()
        off.platforms = [PlatformConfig(key: "psx", gameDirectories: ["/sets"])]
        var on = off
        on.platforms[0].copiesRemoteGames = true
        XCTAssertFalse(AppConfigChanges.matches(off, on), "still a change to save")
        XCTAssertFalse(AppConfigChanges.gameSourcesChanged(off, on))
        XCTAssertFalse(LibraryRescanPolicy.shouldRescan(previous: off, next: on))
        XCTAssertTrue(on.copiesRemoteGames(ofConsole: "psx"))
        XCTAssertFalse(on.copiesRemoteGames(ofConsole: "ps2"))
    }

    func testXboxGamesAreAlwaysCopiedForTheBuiltInPlayer() {
        var config = config()
        config.emulators.append(EmulatorConfig(id: BackendID.libretro, displayName: "", executable: "", mediaDirectories: []))
        config.platforms = [PlatformConfig(key: "xbox"), PlatformConfig(key: "psx")]
        config.consoleEmulators = ["xbox": BackendID.libretro, "psx": BackendID.libretro]
        XCTAssertTrue(config.copiesRemoteGames(ofConsole: "xbox"))
        XCTAssertTrue(config.copiesRemoteGame(ofConsole: "xbox", own: false), "Get Info cannot turn it off")
        XCTAssertFalse(config.copiesRemoteGame(ofConsole: "psx", own: nil))
        XCTAssertTrue(config.copiesRemoteGame(ofConsole: "psx", own: true))
        config.platforms[1].copiesRemoteGames = true
        XCTAssertTrue(config.copiesRemoteGame(ofConsole: "psx", own: nil))
        XCTAssertFalse(config.copiesRemoteGame(ofConsole: "psx", own: false))
        XCTAssertFalse(LibretroSystem.needsLocalGames(ofConsole: "xbox", runBy: "another"), "only our core cannot")
    }

    func testHidingAPlatformRebuildsNothingAndIsStored() throws {
        var shown = config()
        shown.platforms = [PlatformConfig(key: "psx", gameDirectories: ["/sets"]), PlatformConfig(key: "ps2")]
        var hidden = shown
        hidden.platforms[0].isShown = false
        XCTAssertFalse(AppConfigChanges.matches(shown, hidden), "still a change to save")
        XCTAssertFalse(AppConfigChanges.gameSourcesChanged(shown, hidden))
        XCTAssertFalse(LibraryRescanPolicy.shouldRescan(previous: shown, next: hidden))
        XCTAssertEqual(shown.shownConsoles, Set(shown.platforms.map(\.key)))
        XCTAssertEqual(hidden.shownConsoles, shown.shownConsoles.subtracting(["psx"]))

        let stored = try JSONDecoder().decode(PlatformConfig.self, from: JSONEncoder().encode(hidden.platforms[0]))
        XCTAssertFalse(stored.isShown)
        let old = try JSONDecoder().decode(PlatformConfig.self, from: Data(#"{"key":"psx"}"#.utf8))
        XCTAssertTrue(old.isShown, "settings from before show everything")
    }

    func testPlatformFoldersAndPicksRescan() {
        var folders = config()
        folders.platforms = [PlatformConfig(key: "arcade", gameDirectories: ["/sets"])]
        XCTAssertTrue(LibraryRescanPolicy.shouldRescan(previous: config(), next: folders))
        var picks = config()
        picks.consoleEmulators = ["psx": "libretro"]
        XCTAssertTrue(LibraryRescanPolicy.shouldRescan(previous: config(), next: picks))
    }

    func testGunSettingsRestWhileLightGunsAreOff() {
        var on = config()
        on.recoil = RecoilConfig(enabled: true)
        on.sindenBorder = SindenBorderConfig(enabled: true)
        on.gunDaemonEnabled = true
        on.gunCursorEnabled = true
        var off = on
        off.features.set(.lightGuns, isOn: false)

        func inUse(_ config: AppConfig) -> [Bool] {
            [
                AppConfigChanges.recoil(config).enabled, AppConfigChanges.sinden(config).enabled,
                config.usesGunDriver, config.gunsMoveSystemCursor, config.pinsSystemCursor,
            ]
        }
        XCTAssertEqual(inUse(on), Array(repeating: true, count: 5))
        XCTAssertEqual(inUse(off), Array(repeating: false, count: 5))
        XCTAssertTrue(off.gunDaemonEnabled, "still what the user chose")
        XCTAssertTrue(AppConfigChanges.recoilChanged(on, off), "the service stops")
    }

    func testAimCalibrationAndRecoilReachMAME() {
        var calibrated = config()
        calibrated.gunCalibration = [1: GunCalibrationConfig(xMin: 10, xMax: 4000, yMin: 20, yMax: 3900)]
        var recoilOn = config()
        recoilOn.recoil = RecoilConfig(enabled: true)

        XCTAssertTrue(AppConfigChanges.mameLaunchSettingsChanged(config(), calibrated))
        XCTAssertTrue(AppConfigChanges.mameLaunchSettingsChanged(config(), recoilOn))
        XCTAssertFalse(AppConfigChanges.mameLaunchSettingsChanged(config(), config()))
    }

    // MARK: - Library rescan

    func testUnrelatedSettingsDoNotRescan() {
        var next = config()
        next.recoil = RecoilConfig(enabled: true)
        next.sindenBorder = SindenBorderConfig(enabled: true)
        next.cabinetScreenIndex = 1
        next.pinSystemCursor.toggle()
        next.gunCalibration = [1: GunCalibrationConfig()]

        XCTAssertFalse(LibraryRescanPolicy.shouldRescan(previous: config(), next: next))
    }

    func testGameSourceChangeRescans() {
        var next = config()
        next.emulators[0].executable = "/apps/mame2"

        XCTAssertTrue(LibraryRescanPolicy.shouldRescan(previous: config(), next: next))
    }

    func testEnablingArtworkDownloadsRescansToStartThem() {
        var next = config()
        next.downloadArtwork = true

        XCTAssertTrue(LibraryRescanPolicy.shouldRescan(previous: config(), next: next))
    }

    func testThumbnailMapChangeRescansOnlyWhileDownloadsAreOn() {
        var previous = config()
        previous.downloadArtwork = true
        var next = previous
        next.thumbnailSystems = ["mame:arcade": "MAME"]
        var nextOff = next
        nextOff.downloadArtwork = false
        var previousOff = previous
        previousOff.downloadArtwork = false

        XCTAssertTrue(LibraryRescanPolicy.shouldRescan(previous: previous, next: next))
        XCTAssertFalse(LibraryRescanPolicy.shouldRescan(previous: previousOff, next: nextOff))
    }

    func testPathChangeAloneDoesNotRescan() {
        var next = config()
        next.paths = AppPaths(
            supportDirectory: URL(fileURLWithPath: "/tmp/elsewhere"),
            cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
        )

        XCTAssertFalse(LibraryRescanPolicy.shouldRescan(previous: config(), next: next))
    }

    // MARK: - Live updates

    func testRecoilRebuildsOnConfigOrPathChangeOnly() {
        var port = config()
        port.recoil = RecoilConfig(enabled: false, port: 9001)
        var paths = config()
        paths.paths = AppPaths(
            supportDirectory: URL(fileURLWithPath: "/tmp/elsewhere"),
            cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
        )
        var unrelated = config()
        unrelated.cabinetScreenIndex = 3

        XCTAssertTrue(AppConfigChanges.recoilChanged(config(), port))
        XCTAssertTrue(AppConfigChanges.recoilChanged(config(), paths))
        XCTAssertFalse(AppConfigChanges.recoilChanged(config(), unrelated))
    }

    func testNilRecoilAndDisabledRecoilAreTheSame() {
        var disabled = config()
        disabled.recoil = RecoilConfig(enabled: false)

        XCTAssertFalse(AppConfigChanges.recoilChanged(config(), disabled))
    }

    func testSindenThicknessChangeIsDetectedFromNil() {
        var thicker = config()
        thicker.sindenBorder = SindenBorderConfig(enabled: false, borderThickness: 0.05)
        var sameThickness = config()
        sameThickness.sindenBorder = SindenBorderConfig(enabled: true)

        XCTAssertTrue(AppConfigChanges.sindenThicknessChanged(config(), thicker))
        XCTAssertFalse(AppConfigChanges.sindenThicknessChanged(config(), sameThickness))
    }
}
