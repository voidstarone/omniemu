import Foundation

/// Maps raw cabinet input events (gamepad buttons, d-pad, gun hits, painted
/// panel controls) onto navigation actions. Pure state machine with no
/// AppKit or controller references, so the button map, filter-mode
/// branching, and repeat timing are unit-testable. It is the input
/// interpreter layer above the UI: every input source (gamepad, d-pad,
/// gun hits, painted panel controls) is translated here into the same
/// semantic `Action`s, and the window controller executes every action
/// through one `apply(_:)`, so one physical control and another
/// equivalent control cannot diverge.
struct CabinetInputRouter: Sendable {
    enum Action: Equatable, Sendable {
        case activateFilter
        case launchSelected
        case enterFilterMode
        case exitFilterMode
        case moveFilterFocus(dx: Int, dy: Int)
        case moveSelection(dx: Int, dy: Int)
        case scrollFilter(dx: Int)
        case scrollGrid(dx: Int)
        case toggleFavorite
        case exitCabinet
        case activateFilterChip
        /// Selects a game without launching it.
        case select(GameDefinition)
        case launch(GameDefinition)
        /// Swaps the mounted bezel panel: -1 previous, +1 next.
        case switchPanel(dx: Int)
        /// Drops a coin into the cabinet's coin slot.
        case insertCoin
        case none
    }

    enum GunHit: Equatable, Sendable {
        case filterChip
        case filterScroll(dx: Int)
        case game(GameDefinition)
        case miss
    }

    // XInput numbering: A = 1, B = 2, X = 3, Back = 7, Start = 8.
    enum Button {
        static let a = 1
        static let b = 2
        static let x = 3
        static let back = 7
        static let start = 8
    }

    /// How long a held d-pad direction waits before repeating.
    static let dpadRepeatInterval: TimeInterval = 0.14

    private var lastDpad: (x: Int, y: Int) = (0, 0)
    private var lastDpadMove: TimeInterval = 0

    func action(forButton button: Int, filterModeActive: Bool) -> Action {
        switch button {
        case Button.a:
            return filterModeActive ? .activateFilter : .launchSelected
        case Button.b:
            return filterModeActive ? .exitFilterMode : .enterFilterMode
        case Button.start:
            return .exitCabinet
        case Button.x:
            return .toggleFavorite
        case Button.back:
            // Back/Select is the coin button, as on most arcade pads.
            return .insertCoin
        default:
            return .none
        }
    }

    mutating func action(
        forDpadX x: Int,
        y: Int,
        at time: TimeInterval,
        filterModeActive: Bool
    ) -> Action {
        let dpad = (x, y)
        guard dpad != (0, 0) else {
            lastDpad = (0, 0)
            return .none
        }

        let changed = dpad != lastDpad
        let repeating = time - lastDpadMove > Self.dpadRepeatInterval
        var action: Action = .none

        if filterModeActive {
            if changed || repeating {
                action = .moveFilterFocus(dx: x, dy: y)
                lastDpadMove = time
            }
        } else if y == 1 {
            // Up from the grid focuses the filter chips; holding it does not
            // repeat because the chips already have focus.
            if changed {
                action = .enterFilterMode
                lastDpadMove = time
            }
        } else if changed || repeating {
            action = .moveSelection(dx: x, dy: y)
            lastDpadMove = time
        }
        lastDpad = dpad
        return action
    }

    /// A shot or click on a game takes two presses: the first selects it,
    /// a second on the already-selected game launches it. `selectedGame`
    /// is the grid's selection before this press.
    func action(forGunHit hit: GunHit, selectedGame: GameDefinition?) -> Action {
        switch hit {
        case .filterChip: return .activateFilterChip
        case .filterScroll(let dx): return .scrollFilter(dx: dx)
        case .game(let game):
            return game.id == selectedGame?.id ? .launch(game) : .select(game)
        case .miss: return .none
        }
    }

    /// Painted panel controls act like their physical equivalents, so a
    /// select press is the same semantic action as gamepad A or a mouse
    /// click: it activates the focused filter chip in filter mode and
    /// launches the selected game otherwise.
    func action(forPanelControl control: CabinetBezelView.PanelControl, filterModeActive: Bool) -> Action {
        switch control {
        case .dPad(let dx, let dy):
            if filterModeActive {
                return .moveFilterFocus(dx: dx, dy: dy)
            }
            if dy == 1 {
                return .enterFilterMode
            }
            return .moveSelection(dx: dx, dy: dy)
        case .scroll(let direction):
            return .scrollGrid(dx: direction)
        case .select:
            return action(forButton: Button.a, filterModeActive: filterModeActive)
        case .swapPanel(let direction):
            return .switchPanel(dx: direction)
        case .insertCoin:
            return .insertCoin
        }
    }

    mutating func resetDpad() {
        lastDpad = (0, 0)
        lastDpadMove = 0
    }
}
