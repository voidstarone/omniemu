import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Types a key into one process.
@MainActor
protocol EmulatorKeySending: AnyObject {
    /// Whether macOS lets OmniEmu send keys; asks the user when it does not.
    func requestAccess() -> Bool
    func send(_ stroke: EmulatorKeyStroke, to pid: Int32)
}

/// Posts keyboard events straight to the game's process. macOS gates this
/// behind the Accessibility permission.
@MainActor
final class CGEventKeySenderImpl: EmulatorKeySending {
    /// Emulators that poll the keyboard once per frame miss shorter taps.
    private static let holdTime: Duration = .milliseconds(100)

    func requestAccess() -> Bool {
        CGPreflightPostEventAccess() || CGRequestPostEventAccess()
    }

    func send(_ stroke: EmulatorKeyStroke, to pid: Int32) {
        let modifiers = EmulatorKeyStroke.Modifier.allCases.filter(stroke.modifiers.contains)
        var flags: CGEventFlags = []
        for modifier in modifiers {
            flags.insert(modifier.flag)
            post(modifier.keyCode, isDown: true, flags: flags, to: pid)
        }
        post(stroke.keyCode, isDown: true, flags: flags, to: pid)
        Task {
            try? await Task.sleep(for: Self.holdTime)
            var flags = flags
            post(stroke.keyCode, isDown: false, flags: flags, to: pid)
            for modifier in modifiers.reversed() {
                flags.remove(modifier.flag)
                post(modifier.keyCode, isDown: false, flags: flags, to: pid)
            }
        }
    }

    private func post(_ keyCode: UInt16, isDown: Bool, flags: CGEventFlags, to pid: Int32) {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: isDown) else { return }
        // Replaces whatever the user is physically holding (Shift from
        // Shift-Tab) but keeps the function-key marker.
        event.flags = event.flags.intersection(.maskSecondaryFn).union(flags)
        event.postToPid(pid)
    }
}

private extension EmulatorKeyStroke.Modifier {
    var flag: CGEventFlags {
        switch self {
        case .shift: .maskShift
        case .control: .maskControl
        case .option: .maskAlternate
        case .command: .maskCommand
        }
    }

    var keyCode: UInt16 {
        switch self {
        case .shift: UInt16(kVK_Shift)
        case .control: UInt16(kVK_Control)
        case .option: UInt16(kVK_Option)
        case .command: UInt16(kVK_Command)
        }
    }
}
