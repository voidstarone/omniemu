import Foundation

/// What the player tells OmniEmu, which shows the game in its window.
public enum PlayerReport: Codable, Equatable, Sendable {
    /// The game runs; sent once, before anything else.
    case started(PlayerDescription)
    /// A layer to show in the window; a linked game has one per player.
    case layer(SharedLayer)
    /// Sent whenever the kept states change.
    case states([SavedState], hasQuickState: Bool)
    /// Whether states can be saved and loaded at this moment. Sent when a
    /// menu opens, for `StateSupport.whilePlaying`.
    case canUseStates(Bool)
    /// Sent whenever a pad comes or goes, or somebody gets another device.
    case devices(PlayerDevices)
    /// The game could not start, and the player ends.
    case failed(title: String, reason: String)
}

/// What the window and its controls have to know about the game.
public struct PlayerDescription: Codable, Equatable, Sendable {
    public var title: String
    public var usesGuns: Bool
    /// What the keyboard and mouse are to the game.
    public var keyboard: KeyboardRole
    public var stateSupport: StateSupport
    /// Two players share the screen, half each.
    public var isLinked: Bool
    /// Those that can be used in this game.
    public var filters: [PictureFilter]
    public var filter: PictureFilter
    /// From 0 to 1.
    public var volume: Float
    /// Nil for a console, whose speed is not to be changed.
    public var speed: ComputerSpeed?

    public init(
        title: String, usesGuns: Bool, keyboard: KeyboardRole = .gamepad, stateSupport: StateSupport = .always,
        isLinked: Bool, filters: [PictureFilter], filter: PictureFilter, volume: Float, speed: ComputerSpeed? = nil
    ) {
        self.title = title
        self.usesGuns = usesGuns
        self.keyboard = keyboard
        self.stateSupport = stateSupport
        self.isLinked = isLinked
        self.filters = filters
        self.filter = filter
        self.volume = volume
        self.speed = speed
    }
}

/// A layer another process draws into.
public struct SharedLayer: Codable, Equatable, Sendable {
    /// What the window server knows it by.
    public var contextID: UInt32
    /// The part of the view it fills from the left, 1 being all of it.
    public var start: Double
    public var width: Double

    public init(contextID: UInt32, start: Double, width: Double) {
        self.contextID = contextID
        self.start = start
        self.width = width
    }
}
