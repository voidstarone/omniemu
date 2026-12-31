import HIDAccess
import Foundation
import GunCalibrationLib
import GunIdentity
import IOKit
import PlayerControl

/// Sends each gun's fitted aim correction (`GunCalibrationConfig` from
/// `GunAimFit`) to the OmniEmuGunHID driver, which rescales the virtual
/// stick and pad X/Y through it. Emulators reading those (PCSX2,
/// DuckStation, ...) then aim where the barrel points; MAME gets the same
/// bounds as env vars and reads the raw virtual mouse.
///
/// Guns without a fitted correction get the identity range (raw aim):
/// older edge-sampled configs clipped at the gun's Y limit and stretching
/// through them misplaced every shot.
///
/// Transport: vendor feature report 2 on each virtual stick
/// (`[02, xMin, xMax, yMin, yMax]`, u16 little-endian), see
/// OmniEmuGunHIDShared.h. The driver forgets bounds when its process
/// restarts, so OmniEmu sends at startup, after calibration and before every
/// launch.
protocol GunAimCorrectionSyncing {
    func sync(_ calibration: [Int: GunCalibrationConfig]?)
}

final class GunAimCorrectionSyncImpl: GunAimCorrectionSyncing {
    nonisolated static let reportID: UInt8 = VirtualGunIdentity.calibrationFeatureReportID

    private let reports: HIDFeatureReportSending
    private let log: (String) -> Void

    init(reports: HIDFeatureReportSending, log: @escaping (String) -> Void) {
        self.reports = reports
        self.log = log
    }

    func sync(_ calibration: [Int: GunCalibrationConfig]?) {
        let sticks = GunModel.virtualGunStickPIDs.map {
            HIDDeviceMatch.model(vendorID: VirtualGunIdentity.vendorID, productID: Int($0))
        }
        do {
            let results = try reports.send(to: sticks) { stick in
                Self.slot(of: stick).map { Self.report(for: calibration?[$0]) }
            }
            if results.isEmpty { log("OmniEmu aim correction: no gun sticks present") }
            for result in results {
                guard let slot = Self.slot(of: result.device) else { continue }
                log(result.status == kIOReturnSuccess
                    ? "OmniEmu aim correction: slot \(slot) sent"
                    : "OmniEmu aim correction: slot \(slot) send failed (\(String(format: "%#x", result.status)))")
            }
        } catch {
            log("OmniEmu aim correction: cannot open gun sticks (\(String(format: "%#x", error.status)))")
        }
    }

    private static func slot(of stick: HIDDeviceInfo) -> Int? { GunModel.virtualSlot(pid: Int32(stick.productID)) }

    /// Feature report for one slot: report ID then xMin, xMax, yMin, yMax
    /// as u16 LE. Unfitted or missing corrections send the identity range.
    /// The driver's bounds are unsigned, so a fitted minimum below zero
    /// clamps (aim that far past the edge clips anyway).
    nonisolated static func report(for calibration: GunCalibrationConfig?) -> [UInt8] {
        let bounds: [Double]
        if let calibration, calibration.fitted {
            bounds = [calibration.xMin, calibration.xMax, calibration.yMin, calibration.yMax]
        } else {
            let axisMaximum = Double(VirtualGunIdentity.axisMaximum)
            bounds = [0, axisMaximum, 0, axisMaximum]
        }
        let values = bounds.map { UInt16(max(0, min(65535, $0.rounded()))) }
        return [reportID] + values.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    }
}
