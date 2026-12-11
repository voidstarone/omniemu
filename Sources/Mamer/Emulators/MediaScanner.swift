import Foundation

/// One media file found while scanning a configured directory.
struct ScannedMedia: Equatable, Sendable {
    /// The directory entry that produced this file, including its optional
    /// grouping hint.
    let directory: MediaDirectoryConfig
    let url: URL
    /// File name without its extension, e.g. "opwolf" or "Metal Gear Solid 3".
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Enumerates playable media in configured directories. Providers supply the
/// extensions they understand and map the results to their own metadata.
/// Not tied to an actor: scans block on disk I/O and run off the main actor.
protocol MediaScanning: Sendable {
    /// Returns files whose extension is in `extensions` (case-insensitive).
    /// Unreadable directories are logged with `label`/`directoryKind` and
    /// skipped. A configured directory that does not exist is treated as
    /// media that is not installed. `includeSubfolders` also scans one
    /// level of subfolders (disc images often live in per-game folders,
    /// e.g. "Time Crisis 2/Time Crisis 2 (USA).cue").
    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String,
        includeSubfolders: Bool
    ) -> [ScannedMedia]

    /// Returns subdirectories of the configured directories for which
    /// `isGame` is true, e.g. RPCS3 game folders. Each hit becomes one
    /// `ScannedMedia` whose URL is the folder itself.
    func scanFolders(
        directories: [MediaDirectoryConfig],
        label: String,
        isGame: (URL) -> Bool
    ) -> [ScannedMedia]
}

extension MediaScanning {
    /// Flat scan of the configured directories only.
    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String
    ) -> [ScannedMedia] {
        scan(directories: directories, extensions: extensions, label: label, directoryKind: directoryKind, includeSubfolders: false)
    }
}

/// Filesystem-backed media scanner shared by the emulator providers.
final class MediaScannerImpl: MediaScanning {
    private let fs: FileSystem

    init(fs: FileSystem = DefaultFileSystem()) {
        self.fs = fs
    }

    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String,
        includeSubfolders: Bool
    ) -> [ScannedMedia] {
        var media: [ScannedMedia] = []

        for dirConfig in directories {
            guard let entries = listDirectory(dirConfig, label: label, kind: directoryKind, resourceKey: .isRegularFileKey) else {
                continue
            }
            var files = entries
            if includeSubfolders {
                for entry in entries where isDirectory(entry) {
                    files += (try? fs.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
                }
            }
            for file in files where extensions.contains(file.pathExtension.lowercased()) {
                media.append(ScannedMedia(directory: dirConfig, url: file))
            }
        }

        return media
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fs.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    func scanFolders(
        directories: [MediaDirectoryConfig],
        label: String,
        isGame: (URL) -> Bool
    ) -> [ScannedMedia] {
        var media: [ScannedMedia] = []

        for dirConfig in directories {
            guard let folders = listDirectory(dirConfig, label: label, kind: "media", resourceKey: .isDirectoryKey) else {
                continue
            }
            for folder in folders where isGame(folder) {
                media.append(ScannedMedia(directory: dirConfig, url: folder))
            }
        }

        return media
    }

    /// Lists one configured directory, logging unreadable/missing ones with
    /// the caller's labels and returning nil so the scan continues. Shared
    /// by `scan` and `scanFolders` so enumeration and error handling cannot
    /// drift apart.
    private func listDirectory(
        _ dirConfig: MediaDirectoryConfig,
        label: String,
        kind: String,
        resourceKey: URLResourceKey
    ) -> [URL]? {
        let dirURL = URL(fileURLWithPath: (dirConfig.path as NSString).expandingTildeInPath)
        do {
            return try fs.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [resourceKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
                NSLog("%@: %@ directory is missing: %@", label, kind, dirURL.path)
            } else {
                NSLog("%@: cannot read %@ directory %@: %@", label, kind, dirURL.path, error.localizedDescription)
            }
            return nil
        }
    }
}
