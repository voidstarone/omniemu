import Foundation
import PlayerControl

extension GameSave {
    /// What the user knows it by.
    var title: String {
        switch self {
        case .kept(let state): state.date.formatted(date: .abbreviated, time: .standard)
        case .quick: String(localized: "Quick State")
        }
    }
}
