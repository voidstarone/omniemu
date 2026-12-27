import Foundation
import IOKit.hid

/// A Wii Remote the system has as a HID device.
struct AttachedWiiRemote: Equatable, Sendable {
    /// False for an adapter such as the DolphinBar, which shows remotes
    /// whether they are there or not.
    let isBluetooth: Bool
}

protocol WiiRemoteFinder: Sendable {
    func attached() -> [AttachedWiiRemote]
}

/// Looks remotes up without opening them, scanning or pairing.
struct WiiRemoteFinderImpl: WiiRemoteFinder {
    func attached() -> [AttachedWiiRemote] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(manager, SDLWiiRemote.productIDs.map {
            [kIOHIDVendorIDKey: SDLWiiRemote.vendorID, kIOHIDProductIDKey: $0]
        } as CFArray)
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        return devices.compactMap { device in
            func text(_ key: String) -> String { IOHIDDeviceGetProperty(device, key as CFString) as? String ?? "" }
            // Balance Boards have the remote's product number.
            guard !text(kIOHIDProductKey).contains("RVL-WBC") else { return nil }
            return AttachedWiiRemote(isBluetooth: text(kIOHIDTransportKey).hasPrefix("Bluetooth"))
        }
    }
}
