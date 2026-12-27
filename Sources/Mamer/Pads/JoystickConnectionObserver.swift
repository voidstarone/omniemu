import Foundation
import IOKit.hid

/// Notices joysticks being plugged in and out, including the wheels Apple's
/// Game Controller framework leaves out. It does not open them.
@MainActor
final class JoystickConnectionObserver {
    /// Also called once for each device already there.
    var onChange: (() -> Void)?

    private var manager: IOHIDManager?

    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let usages = [kHIDUsage_GD_Joystick, kHIDUsage_GD_GamePad, kHIDUsage_GD_MultiAxisController]
        IOHIDManagerSetDeviceMatchingMultiple(manager, usages.map {
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: $0]
        } as CFArray)
        let changed: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            // Scheduled on the main run loop below, and `stop` ends the
            // callbacks before the observer goes.
            MainActor.assumeIsolated {
                Unmanaged<JoystickConnectionObserver>.fromOpaque(context).takeUnretainedValue().onChange?()
            }
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, changed, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, changed, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        self.manager = manager
    }

    /// Must be called before the observer is let go.
    func stop() {
        guard let manager else { return }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        self.manager = nil
    }
}
