/// The picture of a cabinet that the built-in player draws around an arcade
/// game.
struct ArcadeCabinet: Equatable, Sendable {
    /// The game and its versions, by MAME's names.
    let sets: Set<String>
    /// Its name in the player.
    let art: String

    private static let own = [ArcadeCabinet(sets: ["timecris", "timecrisa", "timecrisj"], art: "time_crisis")]
    /// Fits any game's picture.
    private static let usual = "upright"

    /// Whether the user sees a cabinet around the game: other emulators than
    /// the built-in player draw none.
    static func surrounds(_ game: GameDefinition) -> Bool {
        game.emulatorID == BackendID.libretro && art(for: game) != nil
    }

    /// Nil for a game that is not from an arcade.
    static func art(for game: GameDefinition) -> String? {
        guard game.consoleKey == MAMELauncher.arcadeConsoleKey else { return nil }
        return LibretroRunChoice.linkedCabinet(for: game)?.art ?? own.first { $0.sets.contains(game.launchName) }?.art ?? usual
    }
}
