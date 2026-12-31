import HIDAccess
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
    private var held = HeldKeyboards<ObjectIdentifier>()

    static let matches = [HIDDeviceMatch.usage(kHIDUsage_GD_Keyboard)]

    /// - Parameter access: to `matches`.
    init(access: HIDDeviceAccessing, permission: InputMonitoringPermission) {
        sessions = DeviceSessions(access: access, permission: permission)
        sessions.onAttach = { [weak self] in self?.held.add($0.id, of: ComputerKeyboard.Candidate($0.info).id) }
        sessions.onDetach = { [weak self] device in self?.update { $0.remove(device.id) } }
        sessions.onValue = { [weak self] value, device in
            guard value.element.usagePage == UInt32(kHIDPage_KeyboardOrKeypad),
                  let key = KeyboardUsage.keyCode(of: value.element.usage) else { return }
            self?.update { $0.change(key, on: device.id, isDown: value.value != 0) }
        }
    }

    func start() -> Bool { sessions.start() }

    func stop() {
        sessions.stop()
        held = HeldKeyboards()
    }

    private func update(_ work: (inout HeldKeyboards<ObjectIdentifier>) -> Void) {
        let before = held.keys
        work(&held)
        if held.keys != before { onChange?(held.keys) }
    }
}
