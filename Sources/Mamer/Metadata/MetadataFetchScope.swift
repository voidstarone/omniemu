import Foundation

/// Which games Library > Fetch Metadata asks about. A game is complete
/// when it has an image and the sources know exactly which game it is:
/// the user (or auto-match) matched it, or it carries an exact key of its
/// own. Complete games are only asked about again by Fetch All Metadata.
enum MetadataFetchScope {
    /// The games missing a match or an image. BIOS sets have neither and
    /// never get them, so they are never incomplete.
    static func incomplete(
        _ games: [GameDefinition],
        isMatched: (GameDefinition) -> Bool,
        hasImage: (GameDefinition) -> Bool
    ) -> [GameDefinition] {
        games.filter { game in
            !game.isBios && (!hasImage(game) || !isMatched(game))
        }
    }

    /// Whether the sources look the game up by an exact key rather than
    /// its title: a MAME set name, or a disc serial.
    static func hasExactKey(_ game: GameDefinition) -> Bool {
        game.emulatorID == BackendID.mame || game.serial != nil
    }
}
