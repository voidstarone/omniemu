import CoreFoundation
import HIDAccess

extension HIDDeviceAccessing where Self == HIDDeviceAccessImpl {
    /// The Mac's own devices, for the composition roots. OmniEmu closes devices
    /// in answer to what they report, so it hears of it afterwards.
    static func live(_ matches: [HIDDeviceMatch]) -> HIDDeviceAccessImpl {
        HIDDeviceAccessImpl(matching: matches, on: CFRunLoopGetMain(), opensAll: true, delivery: .afterwards)
    }
}
