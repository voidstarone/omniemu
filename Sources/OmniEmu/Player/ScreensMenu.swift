import AppKit
import PlayerControl

/// The television, the controller's own screen or both side by side.
final class ScreensMenu: LiveMenu {
    init(player: PlayerControlling) { super.init(title: String(localized: "Screens"), player: player) }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        guard let current = player.screens else { return [] }
        return ConsoleScreens.allCases.map { screens in
            let item = ActionItem(screens.title, key: screens.key, modifiers: [.command, .option]) { [weak player] in player?.screens = screens }
            item.state = screens == current ? .on : .off
            return item
        }
    }
}

private extension ConsoleScreens {
    var title: String {
        switch self {
        case .tv: String(localized: "TV")
        case .gamePad: String(localized: "GamePad")
        case .both: String(localized: "TV and GamePad")
        }
    }

    /// With Command and Option. Digits delete save states.
    var key: String {
        switch self {
        case .tv: "v"
        case .gamePad: "g"
        case .both: "a"
        }
    }
}
