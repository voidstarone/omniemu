import Foundation

/// A launcher whose backend can start a game with coins already inserted.
/// Kept apart from `GameLauncher` so backends with no coin mechanism
/// (consoles) do not have to pretend to take credits.
@MainActor
protocol CoinAcceptingLauncher: GameLauncher {
    /// Whether `game` has a coin mechanism the credits can be dropped
    /// into. Coins offered to a game that returns false stay in the
    /// cabinet's coin bank.
    func acceptsCoins(for game: GameDefinition) -> Bool
    /// Starts a game with `credits` coins inserted. Same contract as
    /// `GameLauncher.launch(_:lightGuns:)`.
    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool, credits: Int) -> Bool
}

/// A launcher whose games can be played on a TV.
@MainActor
protocol StreamingLauncher: GameLauncher {
    func canStream(_ game: GameDefinition) -> Bool
    /// - Parameter address: the TV's IPv4 address.
    @discardableResult
    func launch(_ game: GameDefinition, lightGuns: Bool, onTV address: String) -> Bool
}
