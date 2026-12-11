import Foundation

/// Where a DOS game's C: drive lives. Folder games are their own drive;
/// archived games unpack once into a writable folder Mamer owns, so
/// installers, saves and setup choices persist between launches.
protocol DOSGameWorkspace: Sendable {
    /// The folder DOSBox mounts as C: for the game at `media`.
    func driveRoot(for media: URL) -> URL
    /// Makes `driveRoot(for:)` exist, unpacking an archive on its first
    /// launch. Failures are logged; the launch then shows an empty drive.
    func prepare(_ media: URL)
}

/// Unpacks an archive into a folder.
protocol ArchiveExtracting: Sendable {
    /// Unpacks `archive` into `destination`, which must not exist yet.
    /// Leaves nothing at `destination` when it throws.
    func extract(_ archive: URL, to destination: URL) throws
}

final class DOSGameWorkspaceImpl: DOSGameWorkspace {
    private let directory: URL
    private let fs: FileSystem
    private let extractor: ArchiveExtracting

    /// Unpacked archives live in Mamer's support directory, not beside
    /// the archive: media directories are often read-only network shares.
    nonisolated static func defaultDirectory(paths: AppPaths) -> URL {
        paths.supportDirectory.appendingPathComponent("dos", isDirectory: true)
    }

    init(directory: URL, fs: FileSystem = DefaultFileSystem(), extractor: ArchiveExtracting = DittoArchiveExtractor()) {
        self.directory = directory
        self.fs = fs
        self.extractor = extractor
    }

    func driveRoot(for media: URL) -> URL {
        guard isArchive(media) else { return media }
        return directory.appendingPathComponent(media.deletingPathExtension().lastPathComponent, isDirectory: true)
    }

    func prepare(_ media: URL) {
        guard isArchive(media) else { return }
        let root = driveRoot(for: media)
        guard !fs.fileExists(atPath: root.path) else { return }
        do {
            try fs.createDirectory(at: directory, withIntermediateDirectories: true)
            try extractor.extract(media, to: root)
        } catch {
            NSLog("DOSBox Staging: could not unpack %@: %@", media.path, error.localizedDescription)
        }
    }

    private func isArchive(_ media: URL) -> Bool {
        DOSBoxStagingProvider.archiveExtensions.contains(media.pathExtension.lowercased())
    }
}

/// Unpacks zip archives with the system's `ditto`, into a sibling
/// "<destination>.partial" folder first so an interrupted unpack never
/// looks like a finished one.
struct DittoArchiveExtractor: ArchiveExtracting {
    struct Failure: LocalizedError {
        let status: Int32
        var errorDescription: String? { "ditto exited with status \(status)" }
    }

    func extract(_ archive: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        let partial = destination.appendingPathExtension("partial")
        try? fileManager.removeItem(at: partial)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, partial.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? fileManager.removeItem(at: partial)
            throw Failure(status: process.terminationStatus)
        }
        try fileManager.moveItem(at: partial, to: destination)
    }
}
