import Foundation

/// When the in-game overlay may be summoned or must step aside, from the
/// process IDs involved. Pure, so the rules are tested without AppKit.
struct GameOverlayPolicy: Equatable, Sendable {
    let gamePID: Int32
    let ownPID: Int32

    /// Shift-Tab is registered system-wide, so it is held only while the
    /// game is frontmost; everywhere else it stays "previous field".
    func claimsHotKey(frontmostPID: Int32?) -> Bool {
        frontmostPID == gamePID
    }

    /// The Home button also works while OmniEmu itself is frontmost: a game
    /// that never took focus from the cabinet is still being played.
    func acceptsHomeButton(frontmostPID: Int32?) -> Bool {
        frontmostPID == gamePID || frontmostPID == ownPID
    }

    /// Switching to an unrelated app closes the overlay, which would
    /// otherwise float above it.
    func keepsOverlayOpen(frontmostPID: Int32?) -> Bool {
        acceptsHomeButton(frontmostPID: frontmostPID)
    }
}
