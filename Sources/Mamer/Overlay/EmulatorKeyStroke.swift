import Carbon.HIToolbox
import Foundation

/// One key press to send to an emulator.
struct EmulatorKeyStroke: Equatable, Sendable {
    enum Modifier: CaseIterable, Sendable {
        case shift
        case control
        case option
        case command
    }

    let keyCode: UInt16
    var modifiers: Set<Modifier> = []

    init(keyCode: UInt16, modifiers: Set<Modifier> = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Builds a stroke from key names as emulator settings spell them. Nil
    /// for a name this table lacks: no key beats a wrong one.
    init?(keyNames: [String], modifierNames: [String: Modifier] = [:]) {
        var modifiers: Set<Modifier> = []
        var keyCode: UInt16?
        for name in keyNames.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) {
            if let modifier = modifierNames[name] {
                modifiers.insert(modifier)
            } else if keyCode == nil, let code = Self.keyCodes[name] {
                keyCode = code
            } else {
                return nil
            }
        }
        guard let keyCode else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// Lowercased key names to virtual key codes, across the spellings of
    /// the supported emulators.
    private static let keyCodes: [String: UInt16] = {
        let codes: [([String], Int)] = [
            (["escape", "esc"], kVK_Escape), (["tab"], kVK_Tab), (["space"], kVK_Space),
            (["return", "enter"], kVK_Return), (["backspace"], kVK_Delete), (["delete", "del"], kVK_ForwardDelete),
            (["home"], kVK_Home), (["end"], kVK_End),
            (["pageup", "pgup"], kVK_PageUp), (["pagedown", "pgdown", "pgdn"], kVK_PageDown),
            (["quoteleft", "tilde", "backquote"], kVK_ANSI_Grave),
            (["f1"], kVK_F1), (["f2"], kVK_F2), (["f3"], kVK_F3), (["f4"], kVK_F4), (["f5"], kVK_F5),
            (["f6"], kVK_F6), (["f7"], kVK_F7), (["f8"], kVK_F8), (["f9"], kVK_F9), (["f10"], kVK_F10),
            (["f11"], kVK_F11), (["f12"], kVK_F12),
            (["a"], kVK_ANSI_A), (["b"], kVK_ANSI_B), (["c"], kVK_ANSI_C), (["d"], kVK_ANSI_D),
            (["e"], kVK_ANSI_E), (["f"], kVK_ANSI_F), (["g"], kVK_ANSI_G), (["h"], kVK_ANSI_H),
            (["i"], kVK_ANSI_I), (["j"], kVK_ANSI_J), (["k"], kVK_ANSI_K), (["l"], kVK_ANSI_L),
            (["m"], kVK_ANSI_M), (["n"], kVK_ANSI_N), (["o"], kVK_ANSI_O), (["p"], kVK_ANSI_P),
            (["q"], kVK_ANSI_Q), (["r"], kVK_ANSI_R), (["s"], kVK_ANSI_S), (["t"], kVK_ANSI_T),
            (["u"], kVK_ANSI_U), (["v"], kVK_ANSI_V), (["w"], kVK_ANSI_W), (["x"], kVK_ANSI_X),
            (["y"], kVK_ANSI_Y), (["z"], kVK_ANSI_Z),
        ]
        return Dictionary(uniqueKeysWithValues: codes.flatMap { names, code in names.map { ($0, UInt16(code)) } })
    }()
}
