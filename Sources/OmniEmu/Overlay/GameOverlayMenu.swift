import PlayerControl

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
        /// Shows the save states to go back to.
        case states
        /// From them to the menu.
        case back
        /// Saves the player's place, quits the game and shows the library.
        case saveAndLeave
        case quit

        fileprivate var needsConfirmation: Bool {
            switch self {
            case .quit: true
            case .action(let action): action.losesProgress
            case .resume, .emulatorMenu, .states, .back, .saveAndLeave: false
            }
        }
    }

    /// The entries of the page that is shown.
    var items: [Item] { showsStates ? stateItems : mainItems }
    /// The save states are shown instead of the menu.
    private(set) var showsStates = false
    private let mainItems: [Item]
    private let stateItems: [Item]
    private(set) var selection: Item = .resume
    /// Entries that lose unsaved progress take two presses; true after the
    /// selected one's first.
    private(set) var isConfirming = false

    init(hasEmulatorMenu: Bool, canSave: Bool, actions: [RunningGameAction] = [], saves: [GameSave] = []) {
        var direct = actions.map(Item.action)
        // Below saving one.
        if !saves.isEmpty { direct.insert(.states, at: direct.first == .action(.saveState) ? 1 : 0) }
        stateItems = saves.map { .action(.load($0)) } + [.back]
        mainItems = [.resume]
            + direct
            + (hasEmulatorMenu ? [.emulatorMenu] : [])
            + (canSave ? [.saveAndLeave] : [])
            + [.quit]
    }

    var canSave: Bool { mainItems.contains(.saveAndLeave) }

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
            if isConfirming {
                isConfirming = false
            } else if showsStates {
                show(states: false)
            } else {
                return .resume
            }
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
        switch selection {
        case .states: show(states: true)
        case .back: show(states: false)
        default: return selection
        }
        return nil
    }

    private mutating func show(states: Bool) {
        showsStates = states
        isConfirming = false
        selection = states ? stateItems[0] : .states
    }
}
