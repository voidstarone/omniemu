/// What the Mac's keyboard and mouse are to a game.
public enum KeyboardRole: String, Codable, CaseIterable, Sendable {
    public static let option = "--keyboard"

    /// They stand in for a gamepad. The player keeps a few keys for itself.
    case gamepad
    /// They are the computer's own, all keys included.
    case computer

    /// Whether Escape and Tab work the player's window, and Control with Option
    /// does so at once.
    public var leavesPlayerKeys: Bool { self == .gamepad }
}
