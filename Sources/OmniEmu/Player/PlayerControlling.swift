import PlayerControl

/// What the control bar can do to the game.
@MainActor
protocol PlayerControlling: AnyObject, Sendable {
    /// Called when the game was paused, continued, its volume changed or
    /// states became possible or impossible.
    var onChange: (() -> Void)? { get set }
    var isPaused: Bool { get set }
    /// Holds the game while a menu is open, whether or not it is paused.
    var isHeld: Bool { get set }
    var filter: PictureFilter { get set }
    /// The filters that can be used in this game.
    var filters: [PictureFilter] { get }
    var volume: Float { get set }
    /// Of the computer the game runs on; nil for a console.
    var speed: ComputerSpeed? { get set }
    var savedStates: [SavedState] { get }
    var hasQuickState: Bool { get }
    /// States can be saved and loaded now, as far as known.
    var canUseStates: Bool { get }
    /// Who plays with what.
    var devices: PlayerDevices { get }

    func saveState()
    func load(_ state: SavedState)
    func delete(_ state: SavedState)
    func loadQuickState()
    func reset()
    /// Gives a player, counted from 1, a device; nil leaves it to OmniEmu.
    func assign(_ device: InputDevice?, to player: Int)
    /// Gives a player a mouse to themselves; nil leaves it to OmniEmu.
    func assign(mouse: MouseID?, to player: Int)
    /// Somebody has a keyboard or mouse to themselves, but macOS does not let OmniEmu
    /// tell them apart.
    var isInputBlocked: Bool { get }
    /// Shows where the user can allow it.
    func allowInput()
    func quit()
}
