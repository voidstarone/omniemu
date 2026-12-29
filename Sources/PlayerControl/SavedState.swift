import Foundation

/// One kept state.
public struct SavedState: Codable, Equatable, Sendable {
    public let file: URL
    public let date: Date
    /// A PNG of the game at that moment; it may be missing.
    public var picture: URL { file.deletingPathExtension().appendingPathExtension("png") }

    public init(file: URL, date: Date) {
        self.file = file
        self.date = date
    }
}
