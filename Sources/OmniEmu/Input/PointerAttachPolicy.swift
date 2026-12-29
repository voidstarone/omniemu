import Foundation
import IOKit.hid
import GunCalibrationLib

/// Which matched HID devices may become device cursors, decided from the
/// device's identity alone (before its elements are parsed). Pure, so the
/// rules that keep one gun from growing two crosshairs are unit-tested.
enum PointerAttachPolicy {
    enum Rejection: Equatable, Sendable {
        /// Gamepads (PrimaryUsage 5) expose absolute joystick axes; they
        /// are gamepad sources, not pointers. HIDGamepadSource seizes
        /// them, so a cursor record would sit dead while the pad still
        /// navigates.
        case gamepad
        /// Another interface of an already tracked composite device.
        case duplicateInterface
        /// Virtual-HID mode: the gun daemon seizes the real guns, so they
        /// must not be opened; the virtual mice feed the crosshairs.
        case daemonSeizedGun
        /// The virtual joystick twin of a virtual gun mouse; tracking it
        /// too would give one gun two crosshairs.
        case virtualGunStick
    }

    /// First check, on the HID interface: gamepads and second interfaces
    /// of a composite device. Composite guns expose several interfaces
    /// (mouse + joystick) for one physical device, each its own
    /// IOHIDDevice; they share a USB location, which dedupes them. A
    /// device without a location is never a duplicate.
    static func interfaceRejection(primaryUsage: Int,
                                   locationID: UInt64?,
                                   trackedLocationIDs: [UInt64?]) -> Rejection? {
        if primaryUsage == kHIDUsage_GD_GamePad { return .gamepad }
        if let locationID, trackedLocationIDs.contains(locationID) { return .duplicateInterface }
        return nil
    }

    /// Second check, on the product: real guns the daemon owns and the
    /// virtual joysticks.
    static func gunRejection(pid: Int32, ignoreRealGunPIDs: Bool) -> Rejection? {
        if ignoreRealGunPIDs, GunModel.seizedPIDs.contains(pid) { return .daemonSeizedGun }
        if GunModel.virtualGunStickPIDs.contains(pid) { return .virtualGunStick }
        return nil
    }

    /// PIDs the LED ambience layer cares about: physical guns and the
    /// virtual mice that stand in for them under virtual-HID mode.
    static func isGun(pid: Int32) -> Bool {
        GunModel.seizedPIDs.contains(pid) || GunModel.virtualGunMousePIDs.contains(pid)
    }
}
