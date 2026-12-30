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

/// How far below a configured directory a scan looks. Depth 0 lists the
/// directory itself only; depth 1 also its subfolders (disc images often
/// live in per-game folders, e.g. "Time Crisis 2/Time Crisis 2 (USA).cue"),
/// and so on. `skip` prunes folders the scan must not walk into, e.g. game
/// folders whose data directories hold thousands of files. Hidden entries
/// (dot files, macOS "._" AppleDouble files, padding folders) are always
/// skipped.
struct SubfolderScan: Sendable {
    var depth: Int
    var skip: @Sendable (URL) -> Bool

    init(depth: Int, skip: @escaping @Sendable (URL) -> Bool = { _ in false }) {
        self.depth = max(0, depth)
        self.skip = skip
    }

    /// The configured directories only.
    static let none = SubfolderScan(depth: 0)
    /// The configured directories and their direct subfolders.
    static let oneLevel = SubfolderScan(depth: 1)
    /// Deep enough for games left as their archives unpacked: often
    /// "<archive>/<game>/<disc>/<disc>.cue".
    static let unpackedArchives = SubfolderScan(depth: unpackedArchiveDepth)
    static let unpackedArchiveDepth = 3
}

/// Enumerates playable media in configured directories. Providers supply the
/// extensions they understand and map the results to their own metadata.
/// Not tied to an actor: scans block on disk I/O and run off the main actor.
protocol MediaScanning: Sendable {
    /// Returns files whose extension is in `extensions` (case-insensitive),
    /// down to `subfolders.depth` levels below each directory. Unreadable
    /// directories are logged with `label`/`directoryKind` and skipped. A
    /// configured directory that does not exist is treated as media that
    /// is not installed.
    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String,
        subfolders: SubfolderScan
    ) -> [ScannedMedia]

    /// Returns folders below the configured directories for which `isGame`
    /// is true, e.g. RPCS3 game folders, looking `subfolders.depth` levels
    /// deep (depth 0: direct children only). A game folder is never
    /// searched for further games. Each hit becomes one `ScannedMedia`
    /// whose URL is the folder itself.
    func scanFolders(
        directories: [MediaDirectoryConfig],
        label: String,
        subfolders: SubfolderScan,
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
        scan(directories: directories, extensions: extensions, label: label, directoryKind: directoryKind, subfolders: .none)
    }

    /// Game folders directly inside the configured directories.
    func scanFolders(
        directories: [MediaDirectoryConfig],
        label: String,
        isGame: (URL) -> Bool
    ) -> [ScannedMedia] {
        scanFolders(directories: directories, label: label, subfolders: .none, isGame: isGame)
    }
}

/// Filesystem-backed media scanner shared by the emulator providers.
final class MediaScannerImpl: MediaScanning {
    private let fs: FileSystem

    init(fs: FileSystem) {
        self.fs = fs
    }

    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String,
        subfolders: SubfolderScan
    ) -> [ScannedMedia] {
        var media: [ScannedMedia] = []

        for dirConfig in directories {
            guard let entries = listDirectory(dirConfig, label: label, kind: directoryKind, resourceKey: .isRegularFileKey) else {
                continue
            }
            walk(entries, depth: subfolders.depth, skip: subfolders.skip) { file in
                let type = file.pathExtension.lowercased()
                // Most folders have no file type either.
                guard extensions.contains(type), !type.isEmpty || !isDirectory(file) else { return .descend }
                media.append(ScannedMedia(directory: dirConfig, url: file))
                return .stop
            }
        }

        return media
    }

    func scanFolders(
        directories: [MediaDirectoryConfig],
        label: String,
        subfolders: SubfolderScan,
        isGame: (URL) -> Bool
    ) -> [ScannedMedia] {
        var media: [ScannedMedia] = []

        for dirConfig in directories {
            guard let entries = listDirectory(dirConfig, label: label, kind: "media", resourceKey: .isDirectoryKey) else {
                continue
            }
            walk(entries, depth: subfolders.depth, skip: subfolders.skip) { entry in
                guard isDirectory(entry), isGame(entry) else { return .descend }
                media.append(ScannedMedia(directory: dirConfig, url: entry))
                return .stop
            }
        }

        return media
    }

    private enum Visit {
        /// Keep looking inside this entry when it is a folder.
        case descend
        /// The entry was taken; do not look inside it.
        case stop
    }

    /// Visits `entries` and, while `depth` allows, the folders among them,
    /// in name order so results are stable. Hidden entries and folders
    /// `skip` names are never visited.
    private func walk(_ entries: [URL], depth: Int, skip: (URL) -> Bool, visit: (URL) -> Visit) {
        let visible = entries
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for entry in visible {
            guard visit(entry) == .descend, depth > 0, isDirectory(entry), !skip(entry) else { continue }
            let children = (try? fs.contentsOfDirectory(
                at: entry,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            walk(children, depth: depth - 1, skip: skip, visit: visit)
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fs.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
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
