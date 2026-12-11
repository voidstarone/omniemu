import Foundation
import IOKit.hid
import GunCalibrationLib

/// One light-gun-related device found on the USB bus, with the identity
/// the Preferences Controllers tab shows. Physical guns and MamerGunHID
/// virtual devices both appear here; composite guns collapse to one row
/// per physical device.
struct DetectedGun: Equatable, Sendable {
    let model: GunModel
    let productID: Int32
    /// HID product name, e.g. "3A-3H Retro Shooter 2".
    let name: String
    /// Player number (1/2) persisted per PID by the input pipeline, or
    /// nil before the gun's switch has been observed.
    let player: Int?
    /// Gun slot for MamerGunHID virtual devices; nil for physical guns.
    let virtualSlot: Int?
    /// True when the MamerGunHID system extension has claimed the real
    /// gun and publishes virtual devices in its place.
    let seizedByDext: Bool

    /// Display string for the model column: model name plus the PID
    /// identity that classifies it.
    var modelLabel: String {
        let pidText = String(format: "0x%04X", productID)
        switch model {
        case .unknown:
            return "Unknown (\(pidText))"
        default:
            return "\(model.displayName) (\(pidText))"
        }
    }
}

/// One-shot IOKit HID enumeration for gun identification. Deliberately
/// stateless: the Preferences window scans on demand, so it never holds
/// devices open against the running game session. MultiCursorController
/// owns the live input pipeline; this scanner only reads properties.
enum GunScanner {
    /// Enumerates the Generic Desktop HID devices and keeps those whose
    /// product ID `GunModel` classifies (physical guns and MamerGunHID
    /// virtual devices). There is no vendor check: the PID table alone
    /// decides. Composite guns expose one IOHIDDevice per interface; rows
    /// are deduplicated by USB location so one physical gun is one row.
    static func scan(
        players: [Int32: Int] = [:],
        dextActive: Bool = false
    ) -> [DetectedGun] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // Generic Desktop usage page: mice, keyboards and joysticks all
        // carry it, so every interface of a composite gun matches.
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDDeviceUsagePageKey: 0x01] as CFDictionary)
        guard let deviceSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            return []
        }

        var seenLocations = Set<UInt64>()
        var results: [DetectedGun] = []
        let devices = deviceSet.sorted {
            (IOHIDDeviceInfo.productID(of: $0), name(of: $0)) < (IOHIDDeviceInfo.productID(of: $1), name(of: $1))
        }
        for device in devices {
            let pid = IOHIDDeviceInfo.productID(of: device)
            let model = GunModel.classify(pid: pid)
            // Only PIDs GunModel knows list; unknown HIDs are skipped so
            // keyboards and mice never pollute the gun list.
            if model == .unknown { continue }
            // Composite guns: keep the first interface per USB location.
            if let location = IOHIDDeviceInfo.locationID(of: device) {
                guard seenLocations.insert(location).inserted else { continue }
            }
            results.append(DetectedGun(
                model: model,
                productID: pid,
                name: name(of: device),
                player: players[pid],
                virtualSlot: GunModel.virtualSlot(pid: pid),
                seizedByDext: dextActive && GunModel.seizedPIDs.contains(pid)
            ))
        }
        return results
    }

    /// Product name, with the placeholder the Controllers tab shows for an
    /// unnamed device.
    private static func name(of device: IOHIDDevice) -> String {
        IOHIDDeviceInfo.productName(of: device) ?? "Unnamed device"
    }
}
