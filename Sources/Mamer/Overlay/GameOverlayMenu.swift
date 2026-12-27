import Foundation

/// Navigation input for the overlay, whatever device it came from.
enum GameOverlayCommand: Equatable, Sendable {
    case up
    case down
    case activate
    case cancel
}

/// The overlay's menu state: which entry is selected and whether an
/// entry that loses progress still needs its second press. AppKit-free.
struct GameOverlayMenu: Equatable, Sendable {
    enum Item: Equatable, Sendable {
        case resume
        /// Opens the emulator's own in-game menu.
        case emulatorMenu
        /// Acts on the game directly and goes back to it.
        case action(RunningGameAction)
        /// Saves the player's place, quits the game and shows the library.
        case saveAndLeave
        case quit

        fileprivate var needsConfirmation: Bool {
            switch self {
            case .quit: true
            case .action(let action): action.losesProgress
            case .resume, .emulatorMenu, .saveAndLeave: false
            }
        }
    }

    let items: [Item]
    private(set) var selection: Item = .resume
    /// Entries that lose unsaved progress take two presses; true after the
    /// selected one's first.
    private(set) var isConfirming = false

    init(hasEmulatorMenu: Bool, canSave: Bool, actions: [RunningGameAction] = []) {
        items = [.resume]
            + actions.map(Item.action)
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
            guard isConfirming else { return .resume }
            isConfirming = false
        }
        return nil
    }

    mutating func select(_ item: Item) {
        guard item != selection, items.contains(item) else { return }
        selection = item
        isConfirming = false
    }

    private mutating func move(by offset: Int) {
        guard let index = items.firstIndex(of: selection) else { return }
        select(items[(index + offset + items.count) % items.count])
    }

    private mutating func activateSelection() -> Item? {
        if selection.needsConfirmation, !isConfirming {
            isConfirming = true
            return nil
        }
        return selection
    }
}
