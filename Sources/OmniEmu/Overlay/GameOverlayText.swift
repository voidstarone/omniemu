import Foundation

/// AppKit-free copy for the in-game overlay.
enum GameOverlayText {
    static let hints = String(localized: "↑↓ Select     Return / Ⓐ ✕ Choose     Esc / Ⓑ ○ Back     ⇧Tab / Home Resume")

    static let permissionNeeded = String(localized: "macOS must allow OmniEmu to press keys. Turn OmniEmu on in System Settings > Privacy & Security > Accessibility, then try again.")

    static let saving = String(localized: "Saving your place and quitting the game…")
    static let saveTimedOut = String(localized: "The game did not save and quit. It is still running: save inside the game before you quit.")

    static func placeNotSaved(game: String) -> String {
        String(localized: "\(game) quit without saving your place.")
    }

    static func noShortcut(emulator: String) -> String {
        String(localized: "\(emulator) has no usable keyboard shortcut for its menu. Set one in its hotkey settings.")
    }

    /// The line under the menu explaining the selected entry.
    static func detail(for menu: GameOverlayMenu, emulator: String) -> String {
        switch menu.selection {
        case .resume, .emulatorMenu, .back:
            ""
        case .action(.saveState):
            String(localized: "Keeps a new state with a picture of the game. It stays when you quit.")
        case .states:
            String(localized: "Shows the states you saved, with a picture of each.")
        case .action(.load):
            String(localized: "Goes back to the state you saved. Anything since then is lost.")
        case .action(.reset):
            String(localized: "Restarts the game from the beginning. Anything since your last save is lost.")
        case .saveAndLeave:
            String(localized: "Saves your place, then quits the game. Launch it again to continue from here.")
        case .quit:
            menu.canSave
                ? String(localized: "Anything since your last save in the game is lost.")
                : String(localized: "\(emulator) cannot save your place for this game from here. Anything since your last save in the game is lost.")
        }
    }

    static func title(for item: GameOverlayMenu.Item, in menu: GameOverlayMenu, emulator: String) -> String {
        switch item {
        case .resume: String(localized: "Resume Game")
        case .emulatorMenu: String(localized: "\(emulator) Menu")
        case .action(.saveState): String(localized: "Save State")
        case .states: String(localized: "Load State…")
        case .back: String(localized: "Back")
        case .action(.load(let save)): isConfirming(item, in: menu) ? String(localized: "Press Again to Load") : save.title
        case .action(.reset): isConfirming(item, in: menu) ? String(localized: "Press Again to Reset") : String(localized: "Reset Game")
        case .saveAndLeave: String(localized: "Save, Quit & Back to OmniEmu")
        case .quit:
            if isConfirming(item, in: menu) {
                String(localized: "Press Again to Quit")
            } else {
                menu.canSave ? String(localized: "Quit Without Saving") : String(localized: "Quit & Back to OmniEmu")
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
        case 0: return String(localized: "Playing for less than a minute")
        case ..<60: return String(localized: "Playing for \(minutes) min")
        default: return String(localized: "Playing for \(minutes / 60) hr \(minutes % 60) min")
        }
    }
}
