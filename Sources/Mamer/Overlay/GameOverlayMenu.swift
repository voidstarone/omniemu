import Foundation

/// Navigation input for the overlay, whatever device it came from.
enum GameOverlayCommand: Equatable, Sendable {
    case up
    case down
    case activate
    case cancel
}

/// The overlay's menu state: which entry is selected and whether quitting
/// still needs its second press. AppKit-free.
struct GameOverlayMenu: Equatable, Sendable {
    enum Item: Equatable, Sendable {
        case resume
        /// Opens the emulator's own in-game menu.
        case emulatorMenu
        /// Saves the player's place, quits the game and shows the library.
        case saveAndLeave
        case quit
    }

    let items: [Item]
    private(set) var selection: Item = .resume
    /// Quitting loses unsaved progress, so it takes two presses.
    private(set) var isConfirmingQuit = false

    init(hasEmulatorMenu: Bool, canSave: Bool) {
        items = [.resume]
            + (hasEmulatorMenu ? [.emulatorMenu] : [])
            + (canSave ? [.saveAndLeave] : [])
            + [.quit]
    }

    var canSave: Bool { items.contains(.saveAndLeave) }

    /// Applies a command; returns the entry its owner must now carry out.
    mutating func handle(_ command: GameOverlayCommand) -> Item? {
        switch command {
        case .up:
            move(by: -1)
        case .down:
            move(by: 1)
        case .activate:
            return activateSelection()
        case .cancel:
            guard isConfirmingQuit else { return .resume }
            isConfirmingQuit = false
        }
        return nil
    }

    mutating func select(_ item: Item) {
        guard item != selection, items.contains(item) else { return }
        selection = item
        isConfirmingQuit = false
    }

    private mutating func move(by offset: Int) {
        guard let index = items.firstIndex(of: selection) else { return }
        select(items[(index + offset + items.count) % items.count])
    }

    private mutating func activateSelection() -> Item? {
        if selection == .quit, !isConfirmingQuit {
            isConfirmingQuit = true
            return nil
        }
        return selection
    }
}
