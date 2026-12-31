import Foundation

/// Where a DOS game's C: drive lives. Folder games are their own drive;
/// archived games unpack once into a writable folder OmniEmu owns, so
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

    /// Unpacked archives live in OmniEmu's support directory, not beside
    /// the archive: media directories are often read-only network shares.
    nonisolated static func defaultDirectory(paths: AppPaths) -> URL {
        paths.supportDirectory.appendingPathComponent("dos", isDirectory: true)
    }

    init(directory: URL, fs: FileSystem, extractor: ArchiveExtracting) {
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
        DOSGameScannerImpl.archiveExtensions.contains(media.pathExtension.lowercased())
    }
}

/// Unpacks zip archives with the system's `ditto`, into a sibling
/// "<destination>.partial" folder first so an interrupted unpack never
/// looks like a finished one.
struct DittoArchiveExtractorImpl: ArchiveExtracting {
    let files: FileWriting & FileRelocating
    let runner: ProcessRunner

    struct Failure: LocalizedError {
        let result: ProcessResult
        var errorDescription: String? { result.timedOut ? "ditto took too long" : "ditto exited with status \(result.terminationStatus)" }
    }

    /// Long enough for a big game on a slow share.
    static let timeout: TimeInterval = 60 * 60

    func extract(_ archive: URL, to destination: URL) throws {
        let partial = destination.appendingPathExtension("partial")
        try? files.removeItem(at: partial)
        let result = try runner.run(ProcessRequest(
            executable: "/usr/bin/ditto", arguments: ["-x", "-k", archive.path, partial.path], timeout: Self.timeout
        ))
        guard result.succeeded else {
            try? files.removeItem(at: partial)
            throw Failure(result: result)
        }
        try files.moveItem(at: partial, to: destination)
    }
}
