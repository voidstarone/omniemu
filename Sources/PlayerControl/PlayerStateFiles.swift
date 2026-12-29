import Foundation

/// Where one game's save states live; the player writes them and OmniEmu
/// looks for them.
public struct PlayerStateFiles: Equatable, Sendable {
    /// The state "Save State" writes and "Load State" reads.
    public let quick: URL
    /// The state a game is left with through "Save, Quit & Back to OmniEmu".
    public let suspended: URL
    /// The folder of the states kept from the player's own controls.
    public let library: URL

    public init(directory: URL, game: URL) {
        let base = directory.appendingPathComponent(game.deletingPathExtension().lastPathComponent)
        quick = base.appendingPathExtension("state")
        suspended = base.appendingPathExtension("suspended.state")
        library = base.appendingPathExtension("states")
    }
}
