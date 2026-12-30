/// Counts the coins that fall into a machine, whichever way its switches are
/// pressed. Each player has one.
public struct CoinMeter: Equatable, Sendable {
    public private(set) var coins = 0
    private var pressed: [Bool] = []

    public init() {}

    /// Whether any coin fell with this frame.
    /// - Parameter switches: by player, whether theirs is pressed.
    public mutating func count(_ switches: [Bool]) -> Bool {
        let new = switches.indices.count { switches[$0] && !(pressed.indices.contains($0) && pressed[$0]) }
        pressed = switches
        coins += new
        return new > 0
    }
}
