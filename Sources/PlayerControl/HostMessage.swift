import Foundation

/// What OmniEmu, which owns the game's window, tells the player that draws
/// the game in it.
public enum HostMessage: Codable, Equatable, Sendable {
    case view(PlayerViewport)
    case input(HeldInput)
    /// Points right and down since the last message.
    case mouseMoved(x: Double, y: Double)
    /// The same for one mouse, while they are told apart.
    case oneMouseMoved(MouseID, x: Double, y: Double)
    case paused(Bool)
    /// Holds the game while a menu is open, whether or not it is paused.
    case held(Bool)
    case filter(PictureFilter)
    case volume(Float)
    case speed(ComputerSpeed)
    case screens(ConsoleScreens)
    /// Whether OmniEmu's window shows the same as the TV that has the game.
    case duplicate(Bool)
    case performance(PerformancePreset)
    case forceFeedback(ForceFeedback)
    case vibration(ForceFeedback)
    /// Gives a player, counted from 1, something to play with; nil leaves
    /// them to the settings.
    case assign(InputDevice?, player: Int)
    /// Gives a player, counted from 1, a mouse to themselves; nil leaves it to
    /// the settings.
    case assignMouse(MouseID?, player: Int)
    /// Whether the pads play this game, or something elsewhere.
    case takesPads(Bool)
    /// What the guns' buttons do from now on, each as `GunButtonsText`.
    case gunButtons([String])
    case keepState
    /// By the state's file name.
    case loadState(String)
    case deleteState(String)
    case loadQuickState
    case reset
    /// Starts or stops the speedrun timer.
    case runTimer(Bool)
    /// Sets it to zero and stops it.
    case resetTimer
    /// What the timer waits for from now on.
    case runHolds(Set<RunHold>)
    /// All discs of the game share the timer, or this one has its own.
    case shareTimer(Bool)
    /// Runs films as fast as possible, or as they were made.
    case forwardFilms(Bool)
    /// Puts another disc of the game into the drive, by number.
    case insertDisc(Int)
    /// What the cabinet's coin slots say a coin costs.
    case coinPrice(String)
    /// Save and end.
    case quit
}

/// The part of the window that shows the game.
public struct PlayerViewport: Codable, Equatable, Sendable {
    /// In points.
    public var width: Double
    public var height: Double
    /// Pixels per point.
    public var scale: Double
    /// The display the window is on; nil when it is on none.
    public var display: UInt32?

    public init(width: Double, height: Double, scale: Double, display: UInt32?) {
        self.width = width
        self.height = height
        self.scale = scale
        self.display = display
    }
}

/// A place in the whole view, -1...1 from left to right and top to bottom.
public struct ScreenPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// What is held on the keyboard and the mouse, and where that points.
public struct HeldInput: Codable, Equatable, Sendable {
    /// By key position, so layouts do not depend on the language.
    public var keys: Set<Int>
    /// The same by keyboard; nil while they are not told apart.
    public var keyboards: [KeyboardID: Set<Int>]?
    public var mouseButtons: Set<Int>
    /// The same by mouse; nil while they are not told apart.
    public var mice: [MouseID: Set<Int>]?
    /// Where the mouse points, -1...1 from left to right and top to bottom
    /// of the whole view.
    public var aimX: Double
    public var aimY: Double
    /// Where a finger touches the Mac's screen; nil without one.
    public var finger: ScreenPoint?

    public init(
        keys: Set<Int> = [], keyboards: [KeyboardID: Set<Int>]? = nil, mouseButtons: Set<Int> = [],
        mice: [MouseID: Set<Int>]? = nil, aimX: Double = 0, aimY: Double = 0, finger: ScreenPoint? = nil
    ) {
        self.keys = keys
        self.keyboards = keyboards
        self.mice = mice
        self.mouseButtons = mouseButtons
        self.aimX = aimX
        self.aimY = aimY
        self.finger = finger
    }
}
