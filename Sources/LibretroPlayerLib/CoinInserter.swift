/// Drops the coins inserted at the cabinet into an arcade game: the pad's
/// Select is its coin switch.
public struct CoinInserter: Equatable, Sendable {
    /// Seconds of play before the first coin. Arcade boards ignore the coin
    /// switch during their self test, so earlier coins would be lost.
    public static let bootDelay = 10.0
    static let hold = 0.1
    static let gap = 0.4

    private var remaining: Int
    private var played = 0.0
    private var next: Double

    public init(coins: Int, bootDelay: Double = Self.bootDelay) {
        next = bootDelay
        remaining = max(coins, 0)
    }

    /// One more; the slot takes them one after the other.
    public mutating func insert() {
        if remaining == 0 { next = max(next, played) }
        remaining += 1
    }

    /// Whether the switch is pressed in the frame that takes `seconds`.
    public mutating func isPressed(after seconds: Double) -> Bool {
        played += seconds
        guard remaining > 0, played >= next else { return false }
        if played < next + Self.hold { return true }
        remaining -= 1
        next = played + Self.gap
        return false
    }
}
