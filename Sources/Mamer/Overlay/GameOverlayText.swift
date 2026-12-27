import Foundation

/// AppKit-free copy for the in-game overlay.
enum GameOverlayText {
    static let hints = "↑↓ Select     Return / Ⓐ ✕ Choose     Esc / Ⓑ ○ Back     ⇧Tab / Home Resume"

    static let permissionNeeded = "macOS must allow Mamer to press keys. Turn Mamer on in "
        + "System Settings > Privacy & Security > Accessibility, then try again."

    static let saving = "Saving your place and quitting the game…"
    static let saveTimedOut = "The game did not save and quit. It is still running: "
        + "save inside the game before you quit."

    static func placeNotSaved(game: String) -> String {
        "\(game) quit without saving your place."
    }

    static func noShortcut(emulator: String) -> String {
        "\(emulator) has no usable keyboard shortcut for its menu. Set one in its hotkey settings."
    }

    /// The line under the menu explaining the selected entry.
    static func detail(for menu: GameOverlayMenu, emulator: String) -> String {
        switch menu.selection {
        case .resume, .emulatorMenu:
            ""
        case .action(.saveState):
            "Replaces the state you saved before. It stays when you quit."
        case .action(.loadState):
            "Goes back to the state you saved. Anything since then is lost."
        case .action(.reset):
            "Restarts the game from the beginning. Anything since your last save is lost."
        case .saveAndLeave:
            "Saves your place, then quits the game. Launch it again to continue from here."
        case .quit:
            (menu.canSave ? "" : "\(emulator) cannot save your place for this game from here. ")
                + "Anything since your last save in the game is lost."
        }
    }

    static func title(for item: GameOverlayMenu.Item, in menu: GameOverlayMenu, emulator: String) -> String {
        switch item {
        case .resume: "Resume Game"
        case .emulatorMenu: "\(emulator) Menu"
        case .action(.saveState): "Save State"
        case .action(.loadState): isConfirming(item, in: menu) ? "Press Again to Load" : "Load State"
        case .action(.reset): isConfirming(item, in: menu) ? "Press Again to Reset" : "Reset Game"
        case .saveAndLeave: "Save, Quit & Back to Mamer"
        case .quit:
            if isConfirming(item, in: menu) {
                "Press Again to Quit"
            } else {
                menu.canSave ? "Quit Without Saving" : "Quit & Back to Mamer"
            }
        }
    }

    private static func isConfirming(_ item: GameOverlayMenu.Item, in menu: GameOverlayMenu) -> Bool {
        menu.isConfirming && menu.selection == item
    }

    /// "Arcade · 1997", without the year when it is unknown.
    static func subtitle(for game: GameDefinition) -> String {
        [game.consoleTitle, game.year ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func playTime(_ elapsed: TimeInterval) -> String {
        let minutes = Int(max(elapsed, 0)) / 60
        switch minutes {
        case 0: return "Playing for less than a minute"
        case ..<60: return "Playing for \(minutes) min"
        default: return "Playing for \(minutes / 60) hr \(minutes % 60) min"
        }
    }
}
