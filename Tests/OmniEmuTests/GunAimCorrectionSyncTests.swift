import XCTest
@testable import OmniEmu

final class GunAimCorrectionSyncTests: XCTestCase {
    private func values(_ report: [UInt8]) -> [UInt16] {
        stride(from: 1, to: 9, by: 2).map { UInt16(report[$0]) | UInt16(report[$0 + 1]) << 8 }
    }

    func testUnfittedOrMissingSendsIdentity() {
        let legacy = GunCalibrationConfig(xMin: 1633, xMax: 3814, yMin: 412, yMax: 3070)
        XCTAssertEqual(values(GunAimCorrectionSyncImpl.report(for: legacy)), [0, 4095, 0, 4095])
        XCTAssertEqual(values(GunAimCorrectionSyncImpl.report(for: nil)), [0, 4095, 0, 4095])
    }

    func testFittedSendsBoundsClampedToUnsigned() {
        let fitted = GunCalibrationConfig(xMin: -20, xMax: 4100.4, yMin: 120, yMax: 3300, fitted: true)
        let report = GunAimCorrectionSyncImpl.report(for: fitted)
        XCTAssertEqual(report[0], 2)
        XCTAssertEqual(values(report), [0, 4100, 120, 3300])
    }
}
