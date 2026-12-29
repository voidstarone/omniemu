import Foundation

/// Adds the media the user dragged into the library to what a provider's
/// scanner finds in its configured directories, so dragged-in files go
/// through the provider's own reading (serials, titles, cue sheets) like
/// any scanned file. A file the directories already hold is not listed
/// twice.
struct ManualMediaScanner: MediaScanning {
    let base: MediaScanning
    let emulatorID: String
    let source: ManualMediaSource
    let fs: FileSystem

    func scan(
        directories: [MediaDirectoryConfig],
        extensions: Set<String>,
        label: String,
        directoryKind: String,
        subfolders: SubfolderScan
    ) -> [ScannedMedia] {
        let scanned = base.scan(
            directories: directories,
            extensions: extensions,
            label: label,
            directoryKind: directoryKind,
            subfolders: subfolders
        )
        let manual = manualMedia(adding: scanned) { url in
            fs.fileExists(atPath: url.path) && !isDirectory(url) && extensions.contains(url.pathExtension.lowercased())
        }
        return scanned + manual
    }

    func scanFolders(
        directories: [MediaDirectoryConfig],
        label: String,
        subfolders: SubfolderScan,
        isGame: (URL) -> Bool
    ) -> [ScannedMedia] {
        let scanned = base.scanFolders(directories: directories, label: label, subfolders: subfolders, isGame: isGame)
        let manual = manualMedia(adding: scanned) { url in
            isDirectory(url) && isGame(url)
        }
        return scanned + manual
    }

    /// The dragged-in media `accepts` takes, minus files already scanned.
    /// Media on a disconnected volume is skipped; the library keeps its
    /// entry, greyed out, until the volume returns.
    /// Each sits in a directory entry of its own folder, with no group.
    private func manualMedia(adding scanned: [ScannedMedia], accepts: (URL) -> Bool) -> [ScannedMedia] {
        let scannedPaths = Set(scanned.map(\.url.standardizedFileURL.path))
        return source.media(for: emulatorID)
            .map(\.url)
            .filter { !scannedPaths.contains($0.standardizedFileURL.path) && accepts($0) }
            .map { url in
                ScannedMedia(
                    directory: MediaDirectoryConfig(path: url.deletingLastPathComponent().path),
                    url: url
                )
            }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fs.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
