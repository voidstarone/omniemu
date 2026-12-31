/// Which screens are shown, and where, of a console that has several. Raw
/// values are kept in the user's settings.
public enum ConsoleScreens: String, CaseIterable, Codable, Sendable {
    // A television and a controller with a screen of its own.
    case tv, gamePad, both
    // Two screens above each other.
    case stacked, sideBySide, top, touch
    /// The upper one on the TV, the touch screen in OmniEmu's window.
    case apart
}

/// The screens of the game that runs, for its menus.
public struct ScreensChoice: Codable, Equatable, Sendable {
    public var screens: ConsoleScreens
    /// Those to choose from.
    public var offered: [ConsoleScreens]

    public init(screens: ConsoleScreens, offered: [ConsoleScreens]) {
        self.screens = screens
        self.offered = offered
    }

    /// The TV may show one screen and OmniEmu's window the other.
    public var canBeApart: Bool { offered.contains(.apart) }
}

/// How a console's screens are chosen. One of them is a touch screen.
public enum ScreenControl: String, CaseIterable, Sendable {
    public static let option = "--screen-control"

    /// Cemu shows the screens it is told to.
    case cemu
    /// The core draws both screens, the touch screen below the other, and the
    /// player shows what is wanted of them.
    case doubleScreen = "double"

    /// - Parameter onTV: the game is streamed to the TV.
    public func offered(onTV: Bool) -> [ConsoleScreens] {
        switch self {
        case .cemu: [.tv, .gamePad, .both]
        case .doubleScreen: [.stacked, .sideBySide, .top, .touch] + (onTV ? [.apart] : [])
        }
    }

    /// `kept`, or the usual ones where nothing is kept that can be shown.
    public func choice(kept: ConsoleScreens?, onTV: Bool) -> ScreensChoice {
        let offered = offered(onTV: onTV)
        return ScreensChoice(screens: kept.flatMap { offered.contains($0) ? $0 : nil } ?? usual(onTV: onTV), offered: offered)
    }

    private func usual(onTV: Bool) -> ConsoleScreens {
        switch self {
        case .cemu: .tv
        // A television is much wider than high.
        case .doubleScreen: onTV ? .sideBySide : .stacked
        }
    }

    /// What the core has to be told. Each of Cemu's screens is heard while it
    /// is seen.
    public func coreOptions(for screens: ConsoleScreens) -> [String: String] {
        switch self {
        case .cemu:
            let value = switch screens {
            case .gamePad: "gamepad"
            case .both: "both"
            default: "tv"
            }
            return ["cemu_screen": value, "cemu_sound": value]
        case .doubleScreen:
            return [:]
        }
    }
}
