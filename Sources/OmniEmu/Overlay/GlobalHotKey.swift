import Carbon.HIToolbox
import Foundation

/// A system-wide shortcut that can be claimed and given back.
@MainActor
protocol GlobalHotKey: AnyObject {
    var onPressed: (() -> Void)? { get set }
    func register()
    func unregister()
}

/// Shift-Tab through Carbon's hot key API, which needs no Accessibility or
/// Input Monitoring permission and keeps the Tab press from the game.
@MainActor
final class ShiftTabHotKeyImpl: GlobalHotKey {
    private static let id = EventHotKeyID(signature: 0x4D4F_564C, id: 1) // 'MOVL'

    var onPressed: (() -> Void)?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func register() {
        guard hotKey == nil, installHandler() else { return }
        let status = RegisterEventHotKey(
            UInt32(kVK_Tab), UInt32(shiftKey), Self.id, GetEventDispatcherTarget(), 0, &hotKey
        )
        if status != noErr {
            NSLog("OmniEmu overlay: could not register Shift-Tab (%d)", status)
        }
    }

    /// Also removes the event handler, which holds an unretained pointer to
    /// this object; owners must call it before letting go.
    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<ShiftTabHotKeyImpl>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor [weak hotKey] in hotKey?.onPressed?() }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr {
            NSLog("OmniEmu overlay: could not install the hot key handler (%d)", status)
        }
        return status == noErr
    }
}
