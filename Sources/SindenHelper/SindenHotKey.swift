import AppKit
import Carbon.HIToolbox

/// Global hotkey (Cmd+Shift+B) that works without the helper being focused
/// or having any macOS permission, so the border can always be dismissed
/// even while a fullscreen game owns the screen.
@MainActor
final class SindenHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @discardableResult
    func register() -> Bool {
        let hotKeyID = EventHotKeyID(signature: 0x4D414D52, id: 1) // 'MAMR'
        guard RegisterEventHotKey(
            UInt32(kVK_ANSI_B),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &hotKeyRef
        ) == noErr else {
            NSLog("OmniEmu helper: failed to register Cmd+Shift+B hotkey")
            return false
        }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return noErr }
            let hotKey = Unmanaged<SindenHotKey>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor [weak hotKey] in
                hotKey?.action()
            }
            return noErr
        }, 1, &eventType, selfPointer, &handlerRef)
        return status == noErr
    }
}
