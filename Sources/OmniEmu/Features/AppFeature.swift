import Foundation

/// A part of OmniEmu that can be turned on or off as a whole, in the config
/// file. Nothing in the app shows the choice.
struct AppFeature: Identifiable, Equatable, Sendable {
    /// Stored in the config, so it never changes.
    let id: String
    let isOnByDefault: Bool
}

extension AppFeature {
    /// The full-screen game browser inside a drawn arcade cabinet. Without
    /// it, full screen is what it is in any other app.
    static let cabinetMode = AppFeature(id: "cabinetMode", isOnByDefault: false)
}
