import Foundation

/// What the overlay can do to a running game directly, without the
/// emulator's own menu.
enum RunningGameAction: Equatable, Hashable, Sendable {
    case saveState
    case loadState
    case reset

    /// Throws away what was played since the last save.
    var losesProgress: Bool { self != .saveState }
}

/// Carries those actions out, for emulators that can be told to.
@MainActor
protocol RunningGameControlling: AnyObject {
    /// What can be done to `game` right now, in menu order.
    func actions(for game: GameDefinition) -> [RunningGameAction]
    /// The process must not be frozen for long after: it acts on its own
    /// time.
    func perform(_ action: RunningGameAction, on game: GameDefinition, pid: Int32)
}
