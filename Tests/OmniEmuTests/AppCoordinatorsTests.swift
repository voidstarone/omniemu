import XCTest
@testable import OmniEmu

/// The app-level coordinators, exercised before launch (no Sinden helper,
/// no recoil service), which is the state unit tests can reach without
/// spawning processes or touching serial ports.
@MainActor
final class AppCoordinatorsTests: XCTestCase {
    private struct DiskFull: Error {}

    private final class RecordingStatus: SindenStatusDisplay, RecoilStatusDisplay {
        private(set) var sindenStates: [Bool] = []
        private(set) var recoilTexts: [String] = []
        func showSindenMode(enabled: Bool) { sindenStates.append(enabled) }
        func showRecoilStatus(_ text: String) { recoilTexts.append(text) }
    }

    private func config(sinden: SindenBorderConfig? = nil, recoil: RecoilConfig? = nil) -> AppConfig {
        var config = AppConfig(
            emulators: [],
            disabledEmulatorIDs: [],
            cabinetScreenIndex: 0,
            downloadArtwork: false,
            thumbnailSystems: [:],
            recoil: recoil,
            sindenBorder: sinden,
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

    // MARK: - Sinden mode

    func testSindenToggleFlipsPersistsAndShowsTheMode() {
        let status = RecordingStatus()
        var saved: [AppConfig] = []
        let sinden = SindenModeCoordinator(status: status, makeOverlay: { _ in NoSindenHelper() }, save: { saved.append($0) })

        let updated = sinden.toggle(config())

        XCTAssertEqual(updated.sindenBorder?.enabled, true, "no Sinden section means off, so the first toggle turns it on")
        XCTAssertEqual(saved.map { $0.sindenBorder?.enabled }, [true])
        XCTAssertEqual(status.sindenStates, [true])
    }

    func testSindenToggleStillAppliesWhenTheSaveFails() {
        let status = RecordingStatus()
        let sinden = SindenModeCoordinator(status: status, makeOverlay: { _ in NoSindenHelper() }, save: { _ in throw DiskFull() })

        let updated = sinden.toggle(config(sinden: SindenBorderConfig(enabled: true)))

        XCTAssertEqual(updated.sindenBorder?.enabled, false)
        XCTAssertEqual(status.sindenStates, [false])
    }

    func testSindenConfigChangeRefreshesTheMenu() {
        let status = RecordingStatus()
        let sinden = SindenModeCoordinator(status: status, makeOverlay: { _ in NoSindenHelper() }, save: { _ in })

        sinden.configChanged(from: config(), to: config(sinden: SindenBorderConfig(enabled: true, borderThickness: 0.05)))

        XCTAssertEqual(status.sindenStates, [true])
    }

    // MARK: - Recoil

    private static let noService: RecoilCoordinator.MakeService = { _, _, _ in fatalError("no service was wanted") }

    func testDisabledRecoilShowsDisabledAndStartsNothing() {
        let status = RecordingStatus()
        var sessionChanges: [Bool] = []
        let recoil = RecoilCoordinator(status: status, makeService: Self.noService, onSessionChanged: { sessionChanges.append($0) })

        recoil.start(with: config())

        XCTAssertEqual(status.recoilTexts, ["Recoil: disabled"])
        XCTAssertEqual(sessionChanges, [])
    }

    func testRecoilIgnoresUnrelatedConfigChanges() {
        let status = RecordingStatus()
        let recoil = RecoilCoordinator(status: status, makeService: Self.noService, onSessionChanged: { _ in })
        var next = config()
        next.cabinetScreenIndex = 2

        recoil.configChanged(from: config(), to: next)

        XCTAssertEqual(status.recoilTexts, [], "an unchanged recoil config must not rebuild the service")
    }

    func testDisablingRecoilAgainReportsDisabled() {
        let status = RecordingStatus()
        let recoil = RecoilCoordinator(status: status, makeService: Self.noService, onSessionChanged: { _ in })

        recoil.configChanged(from: config(recoil: RecoilConfig(enabled: false, port: 1)), to: config())

        XCTAssertEqual(status.recoilTexts, ["Recoil: disabled"])
    }
}
