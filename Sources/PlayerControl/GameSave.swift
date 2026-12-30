import Foundation

/// A state a game can go back to.
public enum GameSave: Equatable, Sendable {
    case kept(SavedState)
    /// The single state earlier versions wrote over each time. It has neither
    /// a picture nor a date.
    case quick

    /// A PNG of the game at that moment; it may be missing.
    public var picture: URL? {
        switch self {
        case .kept(let state): state.picture
        case .quick: nil
        }
    }
}
