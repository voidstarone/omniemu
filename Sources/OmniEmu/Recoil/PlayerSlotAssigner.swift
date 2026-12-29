import Foundation

/// Assigns player numbers to a list of guns. One rule shared by the recoil
/// service (game sessions) and the gun serial controller (idle LEDs), so
/// the two can never number the same guns differently.
///
/// A gun's identified player (the persisted per-PID assignment, read from
/// the gun's own player switch) wins over its position in the list:
///
/// 1. Identified guns claim their player first, in list order. When two
///    guns claim the same player, the earlier one keeps it.
/// 2. Every other gun then takes the lowest free player number, in list
///    order.
///
/// Two passes on purpose: in a single pass an unidentified gun early in
/// the list takes player 1 positionally and bumps the gun that really is
/// player 1.
enum PlayerSlotAssigner {
    /// - Parameter identifiedPlayers: per gun, the player its identity
    ///   implies, or nil when unknown. Values below 1 count as unknown.
    /// - Returns: the player number for each gun, parallel to the input;
    ///   all distinct and at least 1.
    static func assign(identifiedPlayers: [Int?]) -> [Int] {
        var players = [Int?](repeating: nil, count: identifiedPlayers.count)
        var taken = Set<Int>()

        for (index, identified) in identifiedPlayers.enumerated() {
            guard let identified, identified >= 1, taken.insert(identified).inserted else { continue }
            players[index] = identified
        }

        var nextFree = 1
        return players.map { assigned -> Int in
            if let assigned { return assigned }
            while taken.contains(nextFree) { nextFree += 1 }
            taken.insert(nextFree)
            return nextFree
        }
    }
}
