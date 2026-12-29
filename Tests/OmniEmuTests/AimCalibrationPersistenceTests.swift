import XCTest
@testable import OmniEmu

final class AimCalibrationPersistenceTests: XCTestCase {
    private struct DiskFull: LocalizedError {
        var errorDescription: String? { "disk full" }
    }

    private let calibration = [
        1: GunCalibrationConfig(xMin: 100, xMax: 3900, yMin: 600, yMax: 3400, fitted: true),
    ]

    private func baseConfig() -> AppConfig {
        AppConfig(
            emulators: [],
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
    }

    func testSuccessfulSavePersistsTheCalibrationAndSaysSo() {
        var persisted: AppConfig?

        let outcome = AimCalibrationPersistence.store(calibration, in: baseConfig()) { persisted = $0 }

        XCTAssertEqual(persisted?.gunCalibration, calibration)
        XCTAssertEqual(outcome.config.gunCalibration, calibration)
        XCTAssertNil(outcome.saveError)
        XCTAssertTrue(outcome.logMessage.hasPrefix("OmniEmu: gun aim calibration saved"))
    }

    func testFailedSaveIsReportedAndNeverLoggedAsSaved() {
        let outcome = AimCalibrationPersistence.store(calibration, in: baseConfig()) { _ in throw DiskFull() }

        XCTAssertNotNil(outcome.saveError, "the failure must reach the caller so it can alert the user")
        XCTAssertFalse(outcome.logMessage.contains("calibration saved"), "a failed save must not log success")
        XCTAssertTrue(outcome.logMessage.contains("disk full"))
        XCTAssertEqual(outcome.config.gunCalibration, calibration, "the calibration still applies for this session")
    }
}
