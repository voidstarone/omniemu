/// The coin slots of a cabinet: one per player, whose own coin switch it
/// presses, whoever shoots at it.
public struct CoinSlots: Equatable, Sendable {
    /// How a slot is lit beyond its usual light.
    public enum Glow: Equatable, Sendable {
        case usual
        /// A gun or the mouse points at it.
        case aimed
        case coinFalling
    }

    /// One per gun, as each may drop a coin in.
    private var guns: [CoinButton] = []
    /// By player.
    private var inserters: [CoinInserter]
    private var aimed: Set<Int> = []
    private let bootDelay: Double

    /// - Parameter coins: those the first player has put in already.
    public init(coins: Int, bootDelay: Double) {
        self.bootDelay = bootDelay
        inserters = [CoinInserter(coins: coins, bootDelay: bootDelay)]
    }

    /// Takes the shots at slots, which are no shots in the game.
    public mutating func take(_ aims: inout [GunState], at places: [PicturePlacement]) {
        aimed = Set(places.indices.filter { slot in aims.contains { places[slot].contains($0) } })
        while guns.count < aims.count { guns.append(CoinButton()) }
        while inserters.count < places.count { inserters.append(CoinInserter(coins: 0, bootDelay: bootDelay)) }
        for gun in aims.indices {
            if let slot = guns[gun].slot(shotBy: &aims[gun], at: places) { inserters[slot].insert() }
        }
    }

    /// Whose coin switches are pressed in the frame that takes `seconds`.
    /// Call once per frame.
    public mutating func press(after seconds: Double) -> [Glow] {
        inserters.indices.map { player in
            inserters[player].isPressed(after: seconds) ? .coinFalling : aimed.contains(player) ? .aimed : .usual
        }
    }
}
