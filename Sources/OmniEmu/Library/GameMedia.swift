import Foundation

/// One file a library entry can boot: a disc of a multi-disc set, or one
/// copy of a game the library holds more than once (another region, a
/// MAME clone). The library lists the game once; Get Info picks which of
/// these the launch uses.
struct GameMedia: Codable, Hashable, Sendable {
    let url: URL
    /// The backend's name for this copy, what the launcher passes to the
    /// emulator: the MAME set name, the disc's file name.
    let launchName: String
    /// The serial of this disc; launch-time per-game settings key on it.
    let serial: String?
    /// The copy's own title, e.g. "Virtua Cop (Revision A)".
    let title: String
    /// Disc number within its set; nil for single-disc media.
    let disc: Int?

    /// Shown in the Get Info chooser: the title, then the file it boots.
    var label: String {
        "\(title) · \(url.lastPathComponent)"
    }
}
