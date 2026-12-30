import PlayerControl

/// What the overlay can do to a running game directly, without the
/// emulator's own menu.
enum RunningGameAction: Equatable, Sendable {
    /// Keeps a new state beside the earlier ones.
    case saveState
    case load(GameSave)
    case reset

    /// Throws away what was played since the last save.
    var losesProgress: Bool { self != .saveState }
}

/// Carries those actions out, for emulators that can be told to.
@MainActor
protocol RunningGameControlling: AnyObject {
    /// What can be done to `game` right now, in menu order. Going back to a
    /// state is offered by `saves` instead.
    func actions(for game: GameDefinition, pid: Int32) -> [RunningGameAction]
    /// The states it can go back to, newest first.
    func saves(of game: GameDefinition, pid: Int32) -> [GameSave]
    /// The process must not be frozen for long after: it acts on its own
    /// time.
    func perform(_ action: RunningGameAction, on game: GameDefinition, pid: Int32)
}
