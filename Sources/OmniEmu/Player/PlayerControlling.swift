import PlayerControl

/// The speedrun timer, which the player keeps.
@MainActor
protocol RunTimerControlling: AnyObject {
    var runTimer: RunTimer { get }
    func runTimer(_ isRunning: Bool)
    /// Sets it to zero and stops it.
    func resetRunTimer()
    /// All discs of the game share it; nil for a game on one disc.
    var sharesTimer: Bool? { get set }
    /// What it can wait for in this game.
    var runHolds: [RunHold] { get }
    /// What it does wait for.
    var chosenRunHolds: Set<RunHold> { get set }
    /// What it waits for right now.
    var currentRunHold: RunHold? { get }
}

/// The discs of a game.
@MainActor
protocol DiscControlling: AnyObject {
    /// By number; empty for a game on one disc.
    var discs: [Int] { get }
    /// The one in the drive.
    var disc: Int? { get }
    func insert(disc: Int)
}

/// The films in a game.
@MainActor
protocol FilmControlling: AnyObject {
    /// They run as fast as possible; nil where they are not noticed.
    var forwardsFilms: Bool? { get set }
}

/// The states a game was saved in.
@MainActor
protocol SavedStateControlling: AnyObject {
    var savedStates: [SavedState] { get }
    var hasQuickState: Bool { get }
    /// States can be saved and loaded now, as far as known.
    var canUseStates: Bool { get }
    /// Keeps a new state beside the earlier ones.
    func saveState()
    /// Goes back at once; what was played since is lost.
    func load(_ save: GameSave)
}

extension SavedStateControlling {
    /// All there are, newest first.
    var saves: [GameSave] { savedStates.map(GameSave.kept) + (hasQuickState ? [.quick] : []) }
}

/// How the core shares the Mac's power out.
@MainActor
protocol PerformanceControlling: AnyObject {
    /// Nil for a core without presets.
    var performance: PerformanceChoice? { get set }
}

/// What players feel of the game's steering wheel.
@MainActor
protocol ForceFeedbackControlling: AnyObject {
    /// Nil for a game without a motor in it.
    var forceFeedback: ForceFeedback? { get set }
}

/// How strongly pads shake in the players' hands.
@MainActor
protocol VibrationControlling: AnyObject {
    /// Nil for a game that does not shake them, as far as is known.
    var vibration: ForceFeedback? { get set }
}

/// What the control bar can do to the game.
@MainActor
protocol PlayerControlling: RunTimerControlling, FilmControlling, DiscControlling, SavedStateControlling, PerformanceControlling,
    ForceFeedbackControlling, VibrationControlling, Sendable {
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
    /// Those shown of a console with several; nil for one with one.
    var screens: ScreensChoice? { get set }
    /// Who plays with what.
    var devices: PlayerDevices { get }

    /// Goes back to a state once the user has confirmed it.
    func askToLoad(_ save: GameSave)
    func delete(_ state: SavedState)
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
