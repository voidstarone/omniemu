import HIDAccess
import PlayerControl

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
    let devices: HIDDeviceListing

    func attached() -> [AttachedWiiRemote] {
        devices.devices(matching: SDLWiiRemote.productIDs.map { .model(vendorID: SDLWiiRemote.vendorID, productID: $0) })
            // Balance Boards have the remote's product number.
            .filter { $0.name?.contains("RVL-WBC") != true }
            .map { AttachedWiiRemote(isBluetooth: $0.transport?.hasPrefix("Bluetooth") == true) }
    }
}
