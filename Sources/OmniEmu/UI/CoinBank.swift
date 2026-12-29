import Foundation

/// Credits inserted at the cabinet's coin slot and not yet handed to a
/// game. Pure value type: the window controller owns one, the panel scene
/// only displays its count.
struct CoinBank: Equatable, Sendable {
    /// The most credits the bank holds; the panel counter has two digits.
    static let capacity = 99

    private(set) var credits = 0

    var isFull: Bool { credits >= Self.capacity }

    /// Adds one credit. Returns false, changing nothing, when the bank is
    /// full.
    @discardableResult
    mutating func insert() -> Bool {
        guard !isFull else { return false }
        credits += 1
        return true
    }

    /// Empties the bank and returns the credits it held.
    @discardableResult
    mutating func withdrawAll() -> Int {
        defer { credits = 0 }
        return credits
    }
}
