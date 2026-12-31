import HIDAccess
import IOKit.hid
import PlayerControl

/// Notices joysticks, keyboards and mice being plugged in and out, including the wheels Apple's
/// Game Controller framework leaves out. It does not open them.
@MainActor
protocol JoystickConnectionObserver: AnyObject {
    /// Also called once for each device already there.
    var onChange: (() -> Void)? { get set }
    func start()
    /// Must be called before the observer is let go.
    func stop()
}

extension HIDDeviceMonitorImpl: JoystickConnectionObserver {}

extension [HIDDeviceMatch] {
    /// Everything a player can be given.
    static let playable = [
        kHIDUsage_GD_Joystick, kHIDUsage_GD_GamePad, kHIDUsage_GD_MultiAxisController, kHIDUsage_GD_Keyboard,
        kHIDUsage_GD_Mouse,
    ].map(HIDDeviceMatch.usage)
}
