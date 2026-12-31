import AppKit
import PlayerControl

/// Which of the console's screens are shown, and where.
final class ScreensMenu: LiveMenu {
    init(player: PlayerControlling) { super.init(title: String(localized: "Screens"), player: player) }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        guard let choice = player.screens else { return [] }
        return choice.offered.map { screens in
            let item = ActionItem(screens.title, key: screens.key, modifiers: [.command, .option]) { [weak player] in
                player?.screens?.screens = screens
            }
            item.state = screens == choice.screens ? .on : .off
            return item
        }
    }
}

extension ConsoleScreens {
    var title: String {
        switch self {
        case .tv: String(localized: "TV")
        case .gamePad: String(localized: "GamePad")
        case .both: String(localized: "TV and GamePad")
        case .stacked: String(localized: "Above Each Other")
        case .sideBySide: String(localized: "Side by Side")
        case .top: String(localized: "Top Screen")
        case .touch: String(localized: "Touch Screen")
        case .apart: String(localized: "Top Screen on TV, Touch Screen on Mac")
        }
    }

    /// With Command and Option. Digits delete save states.
    fileprivate var key: String {
        switch self {
        case .tv, .stacked: "v"
        case .gamePad, .touch: "g"
        case .both, .sideBySide: "a"
        case .top: "o"
        case .apart: "s"
        }
    }
}
