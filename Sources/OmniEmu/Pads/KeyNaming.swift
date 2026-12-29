import Carbon.HIToolbox

/// Tells what is printed on a key.
@MainActor
protocol KeyNaming {
    func name(of key: KeyInput) -> String
}

/// Goes by the keyboard layout in use: the key right of Tab is Q or A.
struct KeyNamingImpl: KeyNaming {
    func name(of key: KeyInput) -> String {
        Self.names[key.code] ?? Self.character(of: key).map { Self.keypad.contains(key.code) ? "Num \($0)" : $0 }
            ?? String(localized: "Key \(key.code)")
    }

    /// Keys that type nothing to show.
    private static let names: [Int: String] = [
        kVK_Space: String(localized: "Space"), kVK_Return: String(localized: "Return"),
        kVK_Shift: String(localized: "Left Shift"), kVK_RightShift: String(localized: "Right Shift"),
        kVK_Control: "⌃", kVK_RightControl: "⌃ →", kVK_Option: "⌥", kVK_RightOption: "⌥ →",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_ANSI_KeypadEnter: "⌤", kVK_ANSI_KeypadClear: "⌧",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
    private static let keypad = kVK_ANSI_KeypadDecimal...kVK_ANSI_Keypad9

    private static func character(of key: KeyInput) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(key.code), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return text.isEmpty ? nil : text.uppercased()
    }
}
