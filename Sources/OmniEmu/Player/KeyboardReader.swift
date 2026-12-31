import IOKit.hid
import PlayerControl

/// Reads every keyboard by itself, which the window's own events cannot.
@MainActor
protocol KeyboardReading: AnyObject {
    /// Called with what is held, by keyboard, whenever it changes.
    var onChange: (([KeyboardID: Set<Int>]) -> Void)? { get set }
    /// False when macOS does not let OmniEmu read them.
    func start() -> Bool
    /// Must be called before the reader is let go.
    func stop()
}

@MainActor
final class KeyboardReaderImpl: KeyboardReading {
    var onChange: (([KeyboardID: Set<Int>]) -> Void)?

    private let sessions: DeviceSessions
    private var held = HeldKeyboards<IOHIDDevice>()

    init(permission: InputMonitoringPermission) {
        sessions = DeviceSessions(usage: kHIDUsage_GD_Keyboard, permission: permission)
        sessions.onAttach = { [weak self] in self?.held.add($0, of: ComputerKeyboard.Candidate(HIDDeviceInfo($0)).id) }
        sessions.onDetach = { [weak self] device in self?.update { $0.remove(device) } }
        sessions.onValue = { [weak self] value, device in
            guard value.usagePage == UInt32(kHIDPage_KeyboardOrKeypad),
                  let key = KeyboardUsage.keyCode(of: value.usage) else { return }
            self?.update { $0.change(key, on: device, isDown: value.intValue != 0) }
        }
    }

    func start() -> Bool { sessions.start() }

    func stop() {
        sessions.stop()
        held = HeldKeyboards()
    }

    private func update(_ work: (inout HeldKeyboards<IOHIDDevice>) -> Void) {
        let before = held.keys
        work(&held)
        if held.keys != before { onChange?(held.keys) }
    }
}
