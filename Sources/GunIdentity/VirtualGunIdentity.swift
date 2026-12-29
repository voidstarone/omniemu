import Foundation

/// Identity of the virtual HID devices the OmniEmuGunHID driver extension
/// publishes for each gun slot (mouse, stick, pad), plus the numeric
/// contract OmniEmu shares with it (axis range, calibration feature report).
///
/// Mirrors the `kOmniEmuGun...` constants in
/// Sources/OmniEmuGunHID/OmniEmuGunHIDShared.h and the swallow personalities
/// in its Info.plist; `GunIdentityDriftTests` fails when they diverge.
public enum VirtualGunIdentity {
    // MARK: - Slots

    /// Gun slots the dext publishes, 1-based (`kOmniEmuGunSlotCount`).
    public static let slots: ClosedRange<Int> = 1...2

    // MARK: - Mouse and stick

    /// Vendor id of the virtual mouse and stick: the physical guns' own
    /// (`kOmniEmuGunVirtualVendorID`).
    public static let vendorID = PhysicalGunIdentity.vendorID

    /// Product id of a slot's virtual mouse is this base + slot
    /// (`kOmniEmuGunVirtualMouseProductIDBase`): 0x6001 / 0x6002.
    public static let mouseProductIDBase = 0x6000
    /// Product id of a slot's virtual stick is this base + slot
    /// (`kOmniEmuGunVirtualStickProductIDBase`): 0x6011 / 0x6012.
    public static let stickProductIDBase = 0x6010

    /// Product id of a slot's virtual mouse; nil for a slot the dext does
    /// not publish.
    public static func mouseProductID(slot: Int) -> Int? {
        slots.contains(slot) ? mouseProductIDBase + slot : nil
    }

    /// Product id of a slot's virtual stick; nil for a slot the dext does
    /// not publish.
    public static func stickProductID(slot: Int) -> Int? {
        slots.contains(slot) ? stickProductIDBase + slot : nil
    }

    /// Virtual mouse product ids of every slot.
    public static let mouseProductIDs: Set<Int> = Set(slots.compactMap(mouseProductID(slot:)))
    /// Virtual stick product ids of every slot.
    public static let stickProductIDs: Set<Int> = Set(slots.compactMap(stickProductID(slot:)))

    // MARK: - Pad

    /// The pad twin carries the Xbox 360 wired identity, the only one SDL
    /// honours "GamePad-N" player pinning for (`kOmniEmuGunPadVendorID`,
    /// `kOmniEmuGunPadProductID`). Every slot's pad shares it; the product
    /// string tells them apart.
    public static let padVendorID = 0x045E
    public static let padProductID = 0x028E

    /// USB device version SDL embeds in the joystick GUID: IOKit reports
    /// it for the sticks and the dext pins it on the pads
    /// (`kOmniEmuGunPadVersionNumber`).
    public static let deviceVersionNumber = 0x0200

    /// `GamePad-<n>` number of slot 1's pad; slot N uses this + N - 1
    /// (`kOmniEmuGunPadFirstGamePadNumber`). High numbers keep the guns
    /// clear of the low SDL player indexes real controllers take.
    public static let firstGamePadNumber = 9

    /// `GamePad-<n>` number of a slot's pad (slots are 1-based).
    public static func gamePadNumber(slot: Int) -> Int {
        firstGamePadNumber + slot - 1
    }

    // MARK: - Axes and calibration

    /// Logical maximum of the virtual X/Y axes, 0...4095
    /// (`kOmniEmuGunVirtualAxisMax`). Aim calibration bounds are expressed
    /// in these units.
    public static let axisMaximum = 4095

    /// Feature report id that carries a slot's aim calibration to its
    /// virtual stick (`kOmniEmuGunCalibrationReportID`).
    public static let calibrationFeatureReportID: UInt8 = 2
}
