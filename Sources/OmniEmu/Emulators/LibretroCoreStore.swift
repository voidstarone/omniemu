import Foundation

/// The libretro cores on this Mac. Cores have their own licenses, some
/// non-commercial, so OmniEmu ships none and fetches each when first needed.
@MainActor
protocol LibretroCoreStore: AnyObject {
    /// The core's file, or nil when it is not installed.
    func installedCore(_ core: LibretroCoreID) -> URL?
    /// OmniEmu installed an older build of the core than it now knows.
    func isOutdated(_ core: LibretroCoreID) -> Bool
    /// Downloads the core unless its current build is installed or on its way.
    func install(_ core: LibretroCoreID)
    /// Why the last download failed; nil when it did not, or while another
    /// one runs.
    func failure(of core: LibretroCoreID) -> String?
    func isInstalling(_ core: LibretroCoreID) -> Bool
    /// Runs `handler` whenever a download starts or ends.
    func addObserver(_ handler: @escaping @MainActor () -> Void)
}

/// Downloads each core from its source. An installed core is never replaced, so a
/// game that works keeps working; deleting the file fetches the current build.
/// Only our own builds make way for newer ones, and never one that the user put
/// there: a file beside the core tells which build OmniEmu installed. The one
/// exception is a core that came from libretro before we built it ourselves.
@MainActor
final class LibretroCoreStoreImpl: LibretroCoreStore {
    private let directory: URL
    private let systemDirectory: URL
    private let files: FileSystem & FileRelocating
    private let downloader: FileDownloading
    private let extractor: ZipExtracting
    private var downloads: Set<LibretroCoreID> = []
    private var failures: [LibretroCoreID: String] = [:]
    private var observers: [@MainActor () -> Void] = []

    convenience init(
        folders: LibretroPlayerFolders,
        files: FileSystem & FileRelocating,
        downloader: FileDownloading,
        extractor: ZipExtracting
    ) {
        self.init(
            directory: folders.cores, systemDirectory: folders.system,
            files: files, downloader: downloader, extractor: extractor
        )
    }

    init(
        directory: URL,
        systemDirectory: URL,
        files: FileSystem & FileRelocating,
        downloader: FileDownloading,
        extractor: ZipExtracting
    ) {
        self.directory = directory
        self.systemDirectory = systemDirectory
        self.files = files
        self.downloader = downloader
        self.extractor = extractor
    }

    nonisolated static func downloadURL(for core: LibretroCoreID) -> URL? {
        core.source.flatMap { core.release?.url ?? $0.url(of: core) }
    }

    nonisolated static func supportURL(archive: String) -> URL? {
        URL(string: "https://buildbot.libretro.com/assets/system/\(archive).zip")
    }

    func installedCore(_ core: LibretroCoreID) -> URL? {
        let file = file(for: core)
        return files.fileExists(atPath: file.path) ? file : nil
    }

    func isOutdated(_ core: LibretroCoreID) -> Bool {
        guard let release = core.release, core.source != nil, installedCore(core) != nil else { return false }
        guard let build = try? files.readData(from: buildFile(for: core)) else { return core.replacesLibretroBuild }
        return build != Data(release.sha256.utf8)
    }

    func failure(of core: LibretroCoreID) -> String? { failures[core] }

    func isInstalling(_ core: LibretroCoreID) -> Bool { downloads.contains(core) }

    func addObserver(_ handler: @escaping @MainActor () -> Void) { observers.append(handler) }

    private func notifyObservers() { observers.forEach { $0() } }

    func install(_ core: LibretroCoreID) {
        guard installedCore(core) == nil || isOutdated(core), !downloads.contains(core), let url = Self.downloadURL(for: core) else { return }
        downloads.insert(core)
        failures[core] = nil
        notifyObservers()
        let destination = file(for: core)
        let downloader = downloader(for: core)
        let download = download(url, member: core.fileName, with: downloader)
        // The core comes last: once it is there, everything is.
        let support = core.supportFolder.flatMap { folder in
            Self.supportURL(archive: core.supportArchive ?? folder).map {
                (download: self.download($0, member: "\(folder)/*", with: self.downloader),
                 destination: systemDirectory.appendingPathComponent(folder, isDirectory: true))
            }
        }
        let waiting = incoming.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let libraries = core.librariesFolder.map {
            (download: self.download(url, member: "\($0)/*", with: downloader),
             move: Move(from: waiting.appendingPathComponent($0, isDirectory: true), to: directory.appendingPathComponent($0, isDirectory: true)))
        }
        let build = core.release.map { (file: buildFile(for: core), data: Data($0.sha256.utf8)) }
        Task {
            defer { try? files.removeItem(at: waiting) }
            do {
                if let support, !files.fileExists(atPath: support.destination.path) {
                    try await Self.fetchFolder(support.download, to: support.destination, on: files)
                }
                // Kept aside until the core is there too, as they go together.
                if let libraries { try await Self.fetchFolder(libraries.download, to: libraries.move.from, on: files) }
                try await Self.fetch(download, to: destination, after: libraries?.move, replacing: build != nil, on: files)
                if let build { try files.writeData(build.data, to: build.file, options: .atomic) }
                NSLog("OmniEmu: installed the %@ core", core.displayName)
            } catch {
                NSLog("OmniEmu: cannot install the %@ core: %@", core.displayName, error.localizedDescription)
                failures[core] = error.localizedDescription
            }
            downloads.remove(core)
            notifyObservers()
        }
    }

    /// Unpacks beside the cores, so what is finished moves into place in
    /// one step.
    private func download(_ url: URL, member: String, with downloader: FileDownloading) -> ZippedDatabaseDownload {
        ZippedDatabaseDownload(
            url: url,
            member: member,
            files: files,
            downloader: downloader,
            extractor: extractor,
            scratchDirectory: incoming
        )
    }

    private var incoming: URL { directory.appendingPathComponent(".incoming", isDirectory: true) }

    /// Our own builds are not notarized: their checksums vouch for them.
    private func downloader(for core: LibretroCoreID) -> FileDownloading {
        core.release.map { PinnedDownloaderImpl(pinned: $0, downloader: downloader, files: files) } ?? downloader
    }

    private struct Move: Sendable {
        let from, to: URL

        func run(on disk: FileSystem & FileRelocating) throws {
            if disk.fileExists(atPath: to.path) {
                try disk.replaceItem(at: to, with: from)
            } else {
                try disk.moveItem(at: from, to: to)
            }
        }
    }

    /// For a download whose member is "Folder/*", every file in a folder.
    private nonisolated static func fetchFolder(
        _ download: ZippedDatabaseDownload, to destination: URL, on disk: FileSystem & FileRelocating
    ) async throws {
        try await download.withExtractedFile { files in
            guard !disk.fileExists(atPath: destination.path) else { return }
            try disk.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try disk.moveItem(at: files.deletingLastPathComponent(), to: destination)
        }
    }

    private nonisolated static func fetch(
        _ download: ZippedDatabaseDownload, to destination: URL, after libraries: Move?, replacing: Bool,
        on disk: FileSystem & FileRelocating
    ) async throws {
        try await download.withExtractedFile { file in
            // Another store may have finished the same core first.
            guard replacing || !disk.fileExists(atPath: destination.path) else { return }
            try libraries?.run(on: disk)
            try Move(from: file, to: destination).run(on: disk)
        }
    }

    private func file(for core: LibretroCoreID) -> URL {
        directory.appendingPathComponent(core.fileName)
    }

    private func buildFile(for core: LibretroCoreID) -> URL {
        directory.appendingPathComponent("\(core.name)_libretro.build")
    }
}
