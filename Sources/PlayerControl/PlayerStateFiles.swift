import Foundation

/// Where one game's save states live; the player writes them and OmniEmu
/// looks for them.
public struct PlayerStateFiles: Equatable, Sendable {
    /// The single state earlier versions wrote; it can still be loaded.
    public let quick: URL
    /// The state a game is left with through "Save, Quit & Back to OmniEmu".
    public let suspended: URL
    /// The folder of the states kept from the player's own controls.
    public let library: URL
    /// Where the speedrun timer stood when the game was left.
    public let timer: URL
    /// The same for all discs of the game; nil for a game on one disc.
    public let sharedTimer: URL?

    public init(directory: URL, game: URL, discSet: String? = nil) {
        let base = directory.appendingPathComponent(game.deletingPathExtension().lastPathComponent)
        quick = base.appendingPathExtension("state")
        suspended = base.appendingPathExtension("suspended.state")
        library = base.appendingPathExtension("states")
        timer = base.appendingPathExtension("timer")
        sharedTimer = discSet.map { directory.appendingPathComponent("\($0).discs.timer", isDirectory: false) }
    }
}
