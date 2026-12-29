import Foundation

/// What happens to a file dragged into the library for a backend.
enum MediaImportAction: Equatable, Sendable {
    /// Listed as a game where it lies.
    case add
    /// Installed into the emulator's own storage (PS3 .pkg); never listed
    /// itself.
    case install
}

/// What a backend accepts when media is dragged into the library: files
/// with one of its extensions, for folder-based backends (RPCS3) a game
/// folder, and packages its emulator installs.
struct MediaImportRule: Sendable {
    var extensions: Set<String> = []
    var folders = false
    var installExtensions: Set<String> = []

    static let none = MediaImportRule()

    func action(for url: URL, isDirectory: Bool) -> MediaImportAction? {
        if isDirectory {
            return folders ? .add : nil
        }
        let ext = url.pathExtension.lowercased()
        if installExtensions.contains(ext) { return .install }
        return extensions.contains(ext) ? .add : nil
    }

    func merging(_ other: MediaImportRule) -> MediaImportRule {
        MediaImportRule(
            extensions: extensions.union(other.extensions),
            folders: folders || other.folders,
            installExtensions: installExtensions.union(other.installExtensions)
        )
    }

    func accepts(_ url: URL, isDirectory: Bool) -> Bool {
        action(for: url, isDirectory: isDirectory) != nil
    }
}
