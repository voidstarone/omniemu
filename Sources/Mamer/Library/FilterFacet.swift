import Foundation

/// One stack of checkbox filters (console, genre, controller, players,
/// decade).
/// Built by `GameLibrary` from its entries; rendered by the desktop sidebar
/// and the cabinet chip strips.
struct FilterFacet: Equatable, Sendable {
    enum Name: String, Equatable, Sendable, CaseIterable {
        case console, genre, controller, players, decade

        var title: String {
            switch self {
            case .console: String(localized: "Console")
            case .genre: String(localized: "Genre")
            case .controller: String(localized: "Controller")
            case .players: String(localized: "Players")
            case .decade: String(localized: "Decade")
            }
        }
    }

    struct Option: Equatable, Sendable, Identifiable {
        /// Stable id stored in the `FilterState` selection sets.
        let id: String
        let title: String
        let count: Int
    }

    let name: Name
    let title: String
    let options: [Option]
}
