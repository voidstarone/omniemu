import Foundation

/// The libretro cores on this Mac. Cores have their own licenses, some
/// non-commercial, so Mamer ships none and fetches each when first needed.
@MainActor
protocol LibretroCoreStore: AnyObject {
    /// The core's file, or nil when it is not installed.
    func installedCore(_ core: LibretroCoreID) -> URL?
    /// Downloads the core unless it is installed or on its way.
    func install(_ core: LibretroCoreID)
    /// Why the last download failed; nil when it did not, or while another
    /// one runs.
    func failure(of core: LibretroCoreID) -> String?
}

/// Downloads from libretro's build server, the source RetroArch's own core
/// downloader uses. An installed core is never replaced, so a game that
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
    private let downloader: FileDownloading
    private let extractor: ZipExtracting
    private var downloads: Set<LibretroCoreID> = []
    private var failures: [LibretroCoreID: String] = [:]

    init(
        directory: URL,
        systemDirectory: URL,
        downloader: FileDownloading = URLSessionHTTPClientImpl(),
        extractor: ZipExtracting = UnzipExtractorImpl()
    ) {
        self.directory = directory
        self.systemDirectory = systemDirectory
        self.downloader = downloader
        self.extractor = extractor
    }

    nonisolated static func downloadURL(for core: LibretroCoreID) -> URL? {
        URL(string: "https://buildbot.libretro.com/nightly/apple/osx/\(architecture)/latest/\(core.fileName).zip")
    }

    nonisolated static func supportURL(folder: String) -> URL? {
        URL(string: "https://buildbot.libretro.com/assets/system/\(folder).zip")
    }

    func installedCore(_ core: LibretroCoreID) -> URL? {
        let file = file(for: core)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func failure(of core: LibretroCoreID) -> String? { failures[core] }

    func install(_ core: LibretroCoreID) {
        guard installedCore(core) == nil, !downloads.contains(core), let url = Self.downloadURL(for: core) else { return }
        downloads.insert(core)
        failures[core] = nil
        let destination = file(for: core)
        let download = download(url, member: core.fileName)
        // The core comes last: once it is there, everything is.
        let support = core.supportFolder.flatMap { folder in
            Self.supportURL(folder: folder).map {
                (download: self.download($0, member: "\(folder)/*"),
                 destination: systemDirectory.appendingPathComponent(folder, isDirectory: true))
            }
        }
        Task {
            do {
                if let support, !FileManager.default.fileExists(atPath: support.destination.path) {
                    try await Self.fetchFolder(support.download, to: support.destination)
                }
                try await Self.fetch(download, to: destination)
                NSLog("Mamer: installed the %@ core", core.displayName)
            } catch {
                NSLog("Mamer: cannot install the %@ core: %@", core.displayName, error.localizedDescription)
                failures[core] = error.localizedDescription
            }
            downloads.remove(core)
        }
    }

    /// Unpacks beside the cores, so what is finished moves into place in
    /// one step.
    private func download(_ url: URL, member: String) -> ZippedDatabaseDownload {
        ZippedDatabaseDownload(
            url: url,
            member: member,
            downloader: downloader,
            extractor: extractor,
            scratchDirectory: directory.appendingPathComponent(".incoming", isDirectory: true)
        )
    }

    /// For a download whose member is "Folder/*", every file in a folder.
    private nonisolated static func fetchFolder(_ download: ZippedDatabaseDownload, to destination: URL) async throws {
        try await download.withExtractedFile { files in
            guard !FileManager.default.fileExists(atPath: destination.path) else { return }
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.moveItem(at: files.deletingLastPathComponent(), to: destination)
        }
    }

    private nonisolated static func fetch(_ download: ZippedDatabaseDownload, to destination: URL) async throws {
        try await download.withExtractedFile { file in
            // Another store may have finished the same core first.
            guard !FileManager.default.fileExists(atPath: destination.path) else { return }
            try FileManager.default.moveItem(at: file, to: destination)
        }
    }

    private func file(for core: LibretroCoreID) -> URL {
        directory.appendingPathComponent(core.fileName)
    }
}
