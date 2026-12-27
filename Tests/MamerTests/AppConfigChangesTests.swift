import XCTest
@testable import mamer

final class AppConfigChangesTests: XCTestCase {
    private func config() -> AppConfig {
        AppConfig(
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
            )
        )
    }

    // MARK: - Unapplied changes

    func testIdenticalConfigsHaveNoUnappliedChanges() {
        XCTAssertEqual(UnappliedChange.between(launched: config(), current: config()), [])
    }

    func testLiveSettingsAreNotReportedAsUnapplied() {
        var current = config()
        current.recoil = RecoilConfig(enabled: false, port: 9000)
        current.sindenBorder = SindenBorderConfig(enabled: true, borderThickness: 0.05)
        current.gunCursorEnabled = true
        current.thumbnailSystems = ["mame:arcade": "MAME"]
        current.disabledEmulatorIDs = ["pcsx2"]

        XCTAssertEqual(UnappliedChange.between(launched: config(), current: current), [])
    }

    func testEmulatorEditsNeedARestart() {
        var current = config()
        current.emulators[0].mediaDirectories.append(MediaDirectoryConfig(path: "/Volumes/more"))

        XCTAssertTrue(UnappliedChange.between(launched: config(), current: current).contains(.gameSources))
    }

    func testPlatformFolderEditsNeedARestartAndARescan() {
        var next = config()
        next.platforms = [PlatformConfig(key: "arcade", gameDirectories: ["/sets"], artworkDirectories: ["/snap"])]

        XCTAssertEqual(UnappliedChange.between(launched: config(), current: next), [.gameSources, .artworkPreviews])
        XCTAssertTrue(LibraryRescanPolicy.shouldRescan(previous: config(), next: next))
    }

    func testCabinetScreenNeedsARestart() {
        var current = config()
        current.cabinetScreenIndex = 1

        XCTAssertEqual(UnappliedChange.between(launched: config(), current: current), [.cabinetScreen])
    }

    func testGunDaemonAndCursorPinningChangesNeedARestart() {
        var current = config()
        current.gunDaemonEnabled.toggle()
        current.pinSystemCursor.toggle()

        XCTAssertEqual(UnappliedChange.between(launched: config(), current: current), [.gunDaemon, .systemCursorPinning])
    }

    func testPathChangeReportsDataLocationsAndPreviews() {
        var current = config()
        current.paths = AppPaths(
            supportDirectory: URL(fileURLWithPath: "/tmp/elsewhere"),
            cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
        )

        XCTAssertEqual(UnappliedChange.between(launched: config(), current: current), [.dataLocations, .artworkPreviews])
    }

    func testAimCalibrationAndRecoilToggleReachMAMEOnlyAfterRestart() {
        var calibrated = config()
        calibrated.gunCalibration = [1: GunCalibrationConfig(xMin: 10, xMax: 4000, yMin: 20, yMax: 3900)]
        var recoilOn = config()
        recoilOn.recoil = RecoilConfig(enabled: true)

        XCTAssertEqual(UnappliedChange.between(launched: config(), current: calibrated), [.mameLaunchSettings])
        XCTAssertEqual(UnappliedChange.between(launched: config(), current: recoilOn), [.mameLaunchSettings])
    }

    func testRevertedChangeIsNoLongerUnapplied() {
        var changed = config()
        changed.cabinetScreenIndex = 2
        var reverted = changed
        reverted.cabinetScreenIndex = 0

        XCTAssertEqual(UnappliedChange.between(launched: config(), current: reverted), [])
    }

    func testEveryUnappliedChangeHasASummary() {
        for change in UnappliedChange.allCases {
            XCTAssertFalse(change.summary.isEmpty, "\(change)")
        }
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
