/// Drops the coins inserted at the cabinet into an arcade game: the pad's
/// Select is its coin switch.
public struct CoinInserter: Equatable, Sendable {
    /// Seconds of play before the first coin. Arcade boards ignore the coin
    /// switch during their self test, so earlier coins would be lost.
    static let bootDelay = 10.0
    static let hold = 0.1
    static let gap = 0.4

    private var remaining: Int
    private var played = 0.0
    private var next = Self.bootDelay

    public init(coins: Int) {
        remaining = max(coins, 0)
    }

    /// Whether the switch is pressed in the frame that takes `seconds`.
    public mutating func isPressed(after seconds: Double) -> Bool {
        guard remaining > 0 else { return false }
        played += seconds
        guard played >= next else { return false }
        if played < next + Self.hold { return true }
        remaining -= 1
        next = played + Self.gap
        return false
    }
}
