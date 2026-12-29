import Foundation
import GunIdentity

/// How SDL identifies the OmniEmuGunHID virtual devices, in one place so
/// every emulator config (DuckStation GUID bindings, PCSX2 index
/// bindings, SDL gamecontroller mappings) stays in step with the dext.
///
/// Each gun slot publishes two SDL-visible devices:
/// - the **stick** ("OmniEmu Gun N Stick", VID 0x0483, PID 0x6011/0x6012,
///   `VirtualGunIdentity.stickProductID(slot:)`):
///   addressed by GUID (DuckStation, SDL mappings);
/// - the **pad** (VID 0x045E, PID 0x028E, product "GamePad-<n>"): the
///   same reports under the identity SDL treats as a Steam virtual
///   gamepad, which pins it to player index n-1. Emulators that bind
///   SDL devices by player index (PCSX2's `SDL-<index>`) need that,
///   because IOKit enumeration order is random per launch.
///
/// The numbers come from the `GunIdentity` module (`VirtualGunIdentity`),
/// which mirrors `OmniEmuGunHIDVirtualDevice::newDeviceDescription` and
/// OmniEmuGunHIDShared.h; `GunIdentityDriftTests` keeps the two in step.
enum GunSDLIdentity {
    /// Gun slots the dext publishes.
    nonisolated static let slots = VirtualGunIdentity.slots

    /// `GamePad-<n>` number of slot 1's pad; slot N uses this + N - 1.
    nonisolated static let firstGamePadNumber = VirtualGunIdentity.firstGamePadNumber

    private nonisolated static let stickVendorID = VirtualGunIdentity.vendorID
    private nonisolated static let padVendorID = VirtualGunIdentity.padVendorID
    private nonisolated static let padProductID = VirtualGunIdentity.padProductID
    /// IOKit reports 0x0200 for the sticks; the dext pins the same value
    /// on the pads. SDL embeds it in the GUID verbatim.
    nonisolated static let deviceVersion = VirtualGunIdentity.deviceVersionNumber
    nonisolated static let manufacturer = "OmniEmu"

    /// HID product string of a slot's pad.
    nonisolated static func padProductName(slot: Int) -> String {
        "GamePad-\(gamePadNumber(slot: slot))"
    }

    /// `GamePad-<n>` number of a slot's pad (slots are 1-based).
    private nonisolated static func gamePadNumber(slot: Int) -> Int {
        VirtualGunIdentity.gamePadNumber(slot: slot)
    }

    /// SDL player indexes are zero-based while `GamePad-<n>` numbers are
    /// one-based: SDL pins "GamePad-<n>" to player index n - 1.
    private nonisolated static let gamePadNumberToPlayerIndexOffset = -1

    /// SDL player index of a slot's pad; PCSX2 binds it as `SDL-<index>`.
    nonisolated static func padPlayerIndex(slot: Int) -> Int {
        gamePadNumber(slot: slot) + gamePadNumberToPlayerIndexOffset
    }

    /// USB product id of a slot's stick, from the one table that names
    /// the dext's virtual devices (`VirtualGunIdentity`). Slots outside
    /// `slots` have no stick; asking for one is a programming error.
    private nonisolated static func stickProductID(slot: Int) -> Int {
        guard let productID = VirtualGunIdentity.stickProductID(slot: slot) else {
            preconditionFailure("OmniEmuGunHID publishes no stick for gun slot \(slot)")
        }
        return productID
    }

    /// SDL joystick GUID of a slot's stick, byte-for-byte what SDL
    /// derives on macOS (verified against `SDL_GetJoystickGUID` from
    /// DuckStation's bundled SDL3).
    nonisolated static func stickGuid(slot: Int) -> String {
        guid(vendorID: stickVendorID, productID: stickProductID(slot: slot), product: "OmniEmu Gun \(slot) Stick")
    }

    /// SDL joystick GUID of a slot's pad. Same construction as the stick
    /// (`SDL_CreateJoystickGUID`); the name CRC keeps the two pads apart
    /// from each other and from real Xbox 360 controllers.
    nonisolated static func padGuid(slot: Int) -> String {
        guid(vendorID: padVendorID, productID: padProductID, product: padProductName(slot: slot))
    }

    /// `SDL_CreateJoystickGUID` for a USB device: bus, CRC-16 of
    /// `"<manufacturer> <product>"`, vendor, product, version, as
    /// little-endian u16 hex with zero padding between fields.
    nonisolated static func guid(
        vendorID: Int, productID: Int, version: Int = deviceVersion, manufacturer: String = manufacturer, product: String
    ) -> String {
        let usbBus = 0x03
        let crc = crc16Buypass("\(manufacturer) \(product)")
        func le16(_ value: Int) -> String {
            String(format: "%02x%02x", value & 0xFF, (value >> 8) & 0xFF)
        }
        return le16(usbBus) + le16(Int(crc)) + le16(vendorID) + "0000" + le16(productID) + "0000" + le16(version) + "0000"
    }

    /// CRC-16/BUYPASS, the exact algorithm SDL's `SDL_crc16` implements
    /// (polynomial 0xA001, reflected, init 0). GUIDs embed its result.
    nonisolated static func crc16Buypass(_ text: String) -> UInt16 {
        var crc: UInt16 = 0
        for byte in text.utf8 {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ ((crc & 1) != 0 ? 0xA001 : 0)
            }
        }
        return crc
    }
}
