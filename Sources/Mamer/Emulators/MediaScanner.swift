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
@MainActor
protocol MediaScanning {
    /// Returns files whose extension is in `extensions` (case-insensitive).
    /// Unreadable directories are logged with `label`/`directoryKind` and
    /// skipped. A configured directory that does not exist is treated as
    /// media that is not installed.
    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String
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

/// Filesystem-backed media scanner shared by the emulator providers.
@MainActor
final class MediaScannerImpl: MediaScanning {
    private let fs: FileSystem

    init(fs: FileSystem = DefaultFileSystem()) {
        self.fs = fs
    }

    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String
    ) -> [ScannedMedia] {
        var media: [ScannedMedia] = []

        for dirConfig in directories {
            let dirURL = URL(fileURLWithPath: (dirConfig.path as NSString).expandingTildeInPath)
            let files: [URL]
            do {
                files = try fs.contentsOfDirectory(
                    at: dirURL,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )
            } catch {
                let nsError = error as NSError
                if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
                    NSLog("%@: %@ directory is missing: %@", label, directoryKind, dirURL.path)
                } else {
                    NSLog("%@: cannot read %@ directory %@: %@", label, directoryKind, dirURL.path, error.localizedDescription)
                }
                continue
            }

            for file in files where extensions.contains(file.pathExtension.lowercased()) {
                media.append(ScannedMedia(directory: dirConfig, url: file))
            }
        }

        return media
    }

    func scanFolders(
        directories: [MediaDirectoryConfig],
        label: String,
        isGame: (URL) -> Bool
    ) -> [ScannedMedia] {
        var media: [ScannedMedia] = []

        for dirConfig in directories {
            let dirURL = URL(fileURLWithPath: (dirConfig.path as NSString).expandingTildeInPath)
            let folders: [URL]
            do {
                folders = try fs.contentsOfDirectory(
                    at: dirURL,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
            } catch {
                let nsError = error as NSError
                if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
                    NSLog("%@: media directory is missing: %@", label, dirURL.path)
                } else {
                    NSLog("%@: cannot read media directory %@: %@", label, dirURL.path, error.localizedDescription)
                }
                continue
            }

            for folder in folders where isGame(folder) {
                media.append(ScannedMedia(directory: dirConfig, url: folder))
            }
        }

        return media
    }
}
