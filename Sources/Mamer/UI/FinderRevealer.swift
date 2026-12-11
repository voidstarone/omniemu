import AppKit

/// Shows a game's file in the Finder, for Get Info and the library's
/// context menu.
@MainActor
protocol FileRevealing {
    /// Whether `url`, or a folder above it, can be shown. False when its
    /// volume is not connected.
    func canReveal(_ url: URL) -> Bool
    func reveal(_ url: URL)
}

/// What the Finder should select for a file: the file itself, or the
/// nearest folder above it that still exists when the file was moved or
/// deleted since the last scan. Never the root of the disk, nor anything
/// above a "/Volumes/<name>" root: a disconnected volume has nothing to
/// show, and the folders above it would only mislead.
enum FinderRevealTarget {
    static func url(for url: URL, fileExists: (String) -> Bool) -> URL? {
        var candidate = url.standardizedFileURL
        let volumeRoot = LibraryVolumeTracker.volumeRoot(candidate.path)
        while candidate.path != "/" {
            if let volumeRoot, !candidate.path.hasPrefix(volumeRoot) { return nil }
            if fileExists(candidate.path) {
                return candidate
            }
            candidate = candidate.deletingLastPathComponent()
        }
        return nil
    }
}

struct WorkspaceFileRevealerImpl: FileRevealing {
    private let fs: FileSystem
    private let workspace: NSWorkspace

    init(fs: FileSystem = DefaultFileSystem(), workspace: NSWorkspace = .shared) {
        self.fs = fs
        self.workspace = workspace
    }

    func canReveal(_ url: URL) -> Bool {
        target(for: url) != nil
    }

    func reveal(_ url: URL) {
        guard let target = target(for: url) else { return }
        workspace.activateFileViewerSelecting([target])
    }

    private func target(for url: URL) -> URL? {
        FinderRevealTarget.url(for: url) { fs.fileExists(atPath: $0) }
    }
}
