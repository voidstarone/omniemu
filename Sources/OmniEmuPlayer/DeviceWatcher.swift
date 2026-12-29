import Foundation
import IOKit.hid
import PlayerControl

/// Knows the keyboards and mice, and which one a computer's game is typed on.
@MainActor
protocol DeviceWatching: AnyObject {
    /// Nil without a keyboard.
    var keyboard: ComputerKeyboard? { get }
    /// All that players can be given.
    var connected: [ConnectedKeyboard] { get }
    var mice: [ConnectedMouse] { get }
    /// Called when any of it changed.
    var onChange: (() -> Void)? { get set }
}

/// Goes by what the devices say of themselves. It does not open them, for
/// which macOS would ask the user's permission.
@MainActor
final class DeviceWatcherImpl: DeviceWatching {
    private(set) var keyboard: ComputerKeyboard?
    private(set) var connected: [ConnectedKeyboard] = []
    private(set) var mice: [ConnectedMouse] = []
    var onChange: (() -> Void)?

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    private let lister: InputListerImpl

    init(lister: InputListerImpl) {
        self.lister = lister
        IOHIDManagerSetDeviceMatchingMultiple(manager, ComputerKeyboard.Candidate.matching)
        let changed: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            // Scheduled on the main run loop below.
            MainActor.assumeIsolated {
                Unmanaged<DeviceWatcherImpl>.fromOpaque(context).takeUnretainedValue().look()
            }
        }
        // Lives as long as the process, so the callbacks cannot outlive it.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, changed, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, changed, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        look()
    }

    private func look() {
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let found = ComputerKeyboard(among: devices.map(ComputerKeyboard.Candidate.init))
        let candidates = lister.candidates(among: devices)
        let all = ConnectedKeyboard.all(among: candidates), allMice = ConnectedMouse.all(among: candidates)
        guard found != keyboard || all != connected || allMice != mice else { return }
        keyboard = found
        connected = all
        mice = allMice
        onChange?()
    }
}
