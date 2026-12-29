import XCTest
@testable import OmniEmu

final class GunAimFitTests: XCTestCase {
    private let targets: [(Double, Double)] = [(0.5, 0.5), (0.15, 0.15), (0.85, 0.15), (0.85, 0.85), (0.15, 0.85)]

    /// Shots from a gun whose raw aim is `raw = offset + slope * t`.
    private func shots(xOffset: Double, xSlope: Double, yOffset: Double, ySlope: Double, noise: Double = 0) -> [GunAimFit.Shot] {
        targets.enumerated().map { index, target in
            let jitter = index.isMultiple(of: 2) ? noise : -noise
            return GunAimFit.Shot(targetX: target.0, targetY: target.1,
                                  rawX: xOffset + xSlope * target.0 + jitter,
                                  rawY: yOffset + ySlope * target.1 - jitter)
        }
    }

    func testRecoversDownwardOffset() throws {
        // Gun reads 4% of the screen low: Y raw = 0.04*0.75 + 0.75*t.
        let config = try GunAimFit.fit(shots(xOffset: 0, xSlope: 1, yOffset: 0.03, ySlope: 0.75)).get()
        XCTAssertTrue(config.fitted)
        XCTAssertEqual(config.xMin, 0, accuracy: 0.5)
        XCTAssertEqual(config.xMax, 4095, accuracy: 0.5)
        XCTAssertEqual(config.yMin, 0.03 * 4095, accuracy: 0.5)
        XCTAssertEqual(config.yMax, 0.78 * 4095, accuracy: 0.5)
    }

    func testToleratesSmallJitter() {
        XCTAssertNoThrow(try GunAimFit.fit(shots(xOffset: 0.02, xSlope: 0.95, yOffset: 0, ySlope: 0.75, noise: 0.01)).get())
    }

    func testRejectsMissedTarget() {
        var bad = shots(xOffset: 0, xSlope: 1, yOffset: 0, ySlope: 0.75)
        bad[2] = GunAimFit.Shot(targetX: 0.85, targetY: 0.15, rawX: 0.5, rawY: 0.5)
        guard case .failure(.inconsistent) = GunAimFit.fit(bad) else { return XCTFail("expected inconsistent") }
    }

    func testRejectsFrozenAxes() {
        let frozen = targets.map { GunAimFit.Shot(targetX: $0.0, targetY: $0.1, rawX: 0.4, rawY: 0.4) }
        XCTAssertEqual(GunAimFit.fit(frozen), .failure(.notTracking))
    }

    func testDecodesLegacyConfigAsUnfitted() throws {
        let json = #"{"xMin":1,"xMax":2,"yMin":3,"yMax":4}"#.data(using: .utf8)!
        XCTAssertFalse(try JSONDecoder().decode(GunCalibrationConfig.self, from: json).fitted)
    }
}
