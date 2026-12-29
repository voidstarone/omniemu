import Foundation
import IOKit.hid
import GunCalibrationLib
import GunIdentity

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

    func sync(_ calibration: [Int: GunCalibrationConfig]?) {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches = GunModel.virtualGunStickPIDs.map { pid in
            [kIOHIDVendorIDKey: VirtualGunIdentity.vendorID, kIOHIDProductIDKey: Int(pid)] as [String: Any]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        // Non-exclusive open: SetReport needs an open device, and the
        // sticks stay readable by emulators at the same time.
        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
        guard openResult == kIOReturnSuccess else {
            NSLog("OmniEmu aim correction: cannot open gun sticks (%#x)", openResult)
            return
        }
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            NSLog("OmniEmu aim correction: no gun sticks present")
            return
        }
        for device in devices {
            let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.int32Value ?? 0
            guard let slot = GunModel.virtualSlot(pid: pid) else { continue }
            let report = Self.report(for: calibration?[slot])
            let result = report.withUnsafeBufferPointer { buffer in
                IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(Self.reportID), buffer.baseAddress!, buffer.count)
            }
            if result == kIOReturnSuccess {
                NSLog("OmniEmu aim correction: slot %d sent %@", slot, report.map { String(format: "%02x", $0) }.joined())
            } else {
                NSLog("OmniEmu aim correction: slot %d send failed (%#x)", slot, result)
            }
        }
    }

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
