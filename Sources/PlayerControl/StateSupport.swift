/// When a core can save a game's state and go back to it.
public enum StateSupport: String, Codable, CaseIterable, Sendable {
    public static let option = "--state-support"

    case always
    /// Not in the core's own menus; only the core knows whether it is in one.
    case whilePlaying = "while-playing"
    case never
}
