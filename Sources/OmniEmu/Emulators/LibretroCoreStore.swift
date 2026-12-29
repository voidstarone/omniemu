import Foundation

/// The libretro cores on this Mac. Cores have their own licenses, some
/// non-commercial, so OmniEmu ships none and fetches each when first needed.
@MainActor
protocol LibretroCoreStore: AnyObject {
    /// The core's file, or nil when it is not installed.
    func installedCore(_ core: LibretroCoreID) -> URL?
    /// Downloads the core unless it is installed or on its way.
    func install(_ core: LibretroCoreID)
    /// Why the last download failed; nil when it did not, or while another
    /// one runs.
    func failure(of core: LibretroCoreID) -> String?
    func isInstalling(_ core: LibretroCoreID) -> Bool
    /// Runs `handler` whenever a download starts or ends.
    func addObserver(_ handler: @escaping @MainActor () -> Void)
}

/// Downloads from libretro's build server, the source RetroArch's own core
/// downloader uses, unless the core names another place. An installed core is never replaced, so a game that
/// works keeps working; deleting the file fetches the current build.
@MainActor
final class LibretroCoreStoreImpl: LibretroCoreStore {
    #if arch(arm64)
    private nonisolated static let architecture = "arm64"
    #else
    private nonisolated static let architecture = "x86_64"
    #endif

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
        core.archive ?? URL(string: "https://buildbot.libretro.com/nightly/apple/osx/\(architecture)/latest/\(core.fileName).zip")
    }

    nonisolated static func supportURL(archive: String) -> URL? {
        URL(string: "https://buildbot.libretro.com/assets/system/\(archive).zip")
    }

    func installedCore(_ core: LibretroCoreID) -> URL? {
        let file = file(for: core)
        return files.fileExists(atPath: file.path) ? file : nil
    }

    func failure(of core: LibretroCoreID) -> String? { failures[core] }

    func isInstalling(_ core: LibretroCoreID) -> Bool { downloads.contains(core) }

    func addObserver(_ handler: @escaping @MainActor () -> Void) { observers.append(handler) }

    private func notifyObservers() { observers.forEach { $0() } }

    func install(_ core: LibretroCoreID) {
        guard installedCore(core) == nil, !downloads.contains(core), let url = Self.downloadURL(for: core) else { return }
        downloads.insert(core)
        failures[core] = nil
        notifyObservers()
        let destination = file(for: core)
        let download = download(url, member: core.fileName)
        // The core comes last: once it is there, everything is.
        let support = core.supportFolder.flatMap { folder in
            Self.supportURL(archive: core.supportArchive ?? folder).map {
                (download: self.download($0, member: "\(folder)/*"),
                 destination: systemDirectory.appendingPathComponent(folder, isDirectory: true))
            }
        }
        let libraries = core.librariesFolder.map {
            (download: self.download(url, member: "\($0)/*"), destination: directory.appendingPathComponent($0, isDirectory: true))
        }
        let folders = [support, libraries].compactMap { $0 }
        Task {
            do {
                for folder in folders where !files.fileExists(atPath: folder.destination.path) {
                    try await Self.fetchFolder(folder.download, to: folder.destination, on: files)
                }
                try await Self.fetch(download, to: destination, on: files)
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
    private func download(_ url: URL, member: String) -> ZippedDatabaseDownload {
        ZippedDatabaseDownload(
            url: url,
            member: member,
            files: files,
            downloader: downloader,
            extractor: extractor,
            scratchDirectory: directory.appendingPathComponent(".incoming", isDirectory: true)
        )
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
        _ download: ZippedDatabaseDownload, to destination: URL, on disk: FileSystem & FileRelocating
    ) async throws {
        try await download.withExtractedFile { file in
            // Another store may have finished the same core first.
            guard !disk.fileExists(atPath: destination.path) else { return }
            try disk.moveItem(at: file, to: destination)
        }
    }

    private func file(for core: LibretroCoreID) -> URL {
        directory.appendingPathComponent(core.fileName)
    }
}
