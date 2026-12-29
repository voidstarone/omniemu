/// Shift, Control, Option or Command. macOS reports only that one of them
/// changed and which kinds are held now, not whether that key went down.
public struct ModifierKey: Equatable, Sendable {
    private let keyCode: Int
    /// `NSEvent.ModifierFlags` of its kind.
    private let flag: UInt

    /// Nil for other keys, Caps Lock among them, which stays on.
    public init?(keyCode: Int) {
        guard let flag = Self.flags[keyCode] else { return nil }
        self.keyCode = keyCode
        self.flag = flag
    }

    private static let shift: UInt = 1 << 17, control: UInt = 1 << 18, option: UInt = 1 << 19, command: UInt = 1 << 20
    private static let flags = [
        56: shift, 60: shift, 59: control, 62: control, 58: option, 61: option, 55: command, 54: command,
    ]

    /// Adds or removes the key after it changed.
    public func update(_ held: inout Set<Int>, flags: UInt) {
        if held.contains(keyCode) || flags & flag == 0 {
            held.remove(keyCode)
        } else {
            held.insert(keyCode)
        }
    }
}
