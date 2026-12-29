import Foundation
import GunIdentity

/// Fits a gun's aim correction from trigger pulls on known targets.
///
/// Per axis, a least-squares line `raw = min + t * (max - min)` through the
/// shots, where `t` is the target's screen fraction and `raw` the gun's
/// reading in virtual-device units (0...4095). The result is the raw value
/// at each screen edge: exactly the bounds MAME's lightgun provider and the
/// OmniEmuGunHID driver map onto the screen. Shooting real targets with real
/// trigger pulls captures what on-gun calibration leaves behind (the
/// RetroShooter firmware samples ~0.1 s after the pull, so its mapping
/// carries a small hand-movement bias).
enum GunAimFit {
    struct Shot: Equatable {
        /// Target screen fraction, top-left origin.
        let targetX: Double
        let targetY: Double
        /// Gun reading, normalized against the virtual 0...4095 range.
        let rawX: Double
        let rawY: Double
    }

    enum Failure: Error, Equatable {
        case tooFewShots
        /// Aim does not move with the target (frozen axes or wrong order).
        case notTracking
        /// Shots disagree with any straight-line mapping by more than
        /// `maxResidual` of the screen: someone missed a target.
        case inconsistent(worst: Double, shot: Int)
    }

    /// Largest tolerated miss after fitting, as a screen fraction.
    static let maxResidual = 0.06

    /// Virtual-device axis maximum (4095): fitted bounds are expressed in
    /// the units the OmniEmuGunHID driver and MAME map onto the screen.
    private static let axisMaximum = Double(VirtualGunIdentity.axisMaximum)

    static func fit(_ shots: [Shot]) -> Result<GunCalibrationConfig, Failure> {
        guard shots.count >= 3 else { return .failure(.tooFewShots) }
        guard let x = line(shots.map { ($0.targetX, $0.rawX) }),
              let y = line(shots.map { ($0.targetY, $0.rawY) }) else {
            return .failure(.notTracking)
        }
        // Residuals in screen fractions: invert the fitted line.
        let misses = shots.map { shot in
            max(abs((shot.rawX - x.offset) / x.slope - shot.targetX),
                abs((shot.rawY - y.offset) / y.slope - shot.targetY))
        }
        if let worst = misses.max(), worst > maxResidual, let index = misses.firstIndex(of: worst) {
            return .failure(.inconsistent(worst: worst, shot: index))
        }
        return .success(GunCalibrationConfig(
            xMin: x.offset * axisMaximum,
            xMax: (x.offset + x.slope) * axisMaximum,
            yMin: y.offset * axisMaximum,
            yMax: (y.offset + y.slope) * axisMaximum,
            fitted: true
        ))
    }

    /// Least-squares `raw = offset + slope * t`; nil when the aim does not
    /// increase with the target (slope too small or negative).
    private static func line(_ points: [(t: Double, raw: Double)]) -> (offset: Double, slope: Double)? {
        let n = Double(points.count)
        let meanT = points.map(\.t).reduce(0, +) / n
        let meanR = points.map(\.raw).reduce(0, +) / n
        let covariance = points.map { ($0.t - meanT) * ($0.raw - meanR) }.reduce(0, +)
        let variance = points.map { ($0.t - meanT) * ($0.t - meanT) }.reduce(0, +)
        guard variance > 0 else { return nil }
        let slope = covariance / variance
        guard slope > 0.1 else { return nil }
        return (meanR - slope * meanT, slope)
    }
}
