/// Which screens the window shows of a console whose controller has one of
/// its own. Raw values are kept in the user's settings.
public enum ConsoleScreens: String, CaseIterable, Codable, Sendable {
    case tv, gamePad, both
}

/// How a core is told which screens to show. Its controller's screen is a
/// touch screen.
public enum ScreenControl: String, CaseIterable, Sendable {
    public static let option = "--screen-control"

    case cemu

    /// Each screen is heard while it is seen.
    public func coreOptions(for screens: ConsoleScreens) -> [String: String] {
        switch self {
        case .cemu:
            let value = switch screens {
            case .tv: "tv"
            case .gamePad: "gamepad"
            case .both: "both"
            }
            return ["cemu_screen": value, "cemu_sound": value]
        }
    }
}
