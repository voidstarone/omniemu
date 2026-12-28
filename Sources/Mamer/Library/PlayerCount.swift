import Foundation

/// The player-count choices the filter offers. A game counts under the
/// most players it takes at once, so "3-4 Players" lists the games worth
/// picking for a group of that size. Declaration order is display order.
enum PlayerCount: String, CaseIterable, Sendable {
    case one, two, threeOrFour, fiveOrMore
    /// No source says how many can play.
    case unknown

    init(maxPlayers: Int?) {
        switch maxPlayers {
        case .some(1): self = .one
        case .some(2): self = .two
        case .some(3...4): self = .threeOrFour
        case .some(5...): self = .fiveOrMore
        default: self = .unknown
        }
    }

    var label: String {
        switch self {
        case .one: String(localized: "1 Player")
        case .two: String(localized: "2 Players")
        case .threeOrFour: String(localized: "3–4 Players")
        case .fiveOrMore: String(localized: "5+ Players")
        case .unknown: String(localized: "Unknown")
        }
    }
}
