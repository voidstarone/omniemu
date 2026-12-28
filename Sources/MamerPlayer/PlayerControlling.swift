import LibretroPlayerLib

/// What the control bar can do to the game.
@MainActor
protocol PlayerControlling: AnyObject, Sendable {
    /// Called when the game was paused, continued or its volume changed.
    var onChange: (() -> Void)? { get set }
    var isPaused: Bool { get set }
    /// Holds the game while a menu is open, whether or not it is paused.
    var isHeld: Bool { get set }
    var filter: PictureFilter { get set }
    /// The filters that can be used in this game.
    var filters: [PictureFilter] { get }
    var volume: Float { get set }
    var savedStates: [SavedState] { get }
    var hasQuickState: Bool { get }

    func saveState()
    func load(_ state: SavedState)
    func delete(_ state: SavedState)
    func loadQuickState()
    func reset()
    func quit()
}
