import Foundation

/// The libretro cores on this Mac. Cores have their own licenses, some
/// non-commercial, so OmniEmu ships none and fetches each when first needed.
@MainActor
protocol LibretroCoreStore: AnyObject {
    /// The core's file, or nil when it is not installed.
    func installedCore(_ core: LibretroCoreID) -> URL?
    /// OmniEmu installed an older build of the core than it needs.
    func isOutdated(_ core: LibretroCoreID) -> Bool
    /// Downloads the core unless its current build is installed or on its way.
    func install(_ core: LibretroCoreID)
    /// Fetches newer builds of those cores that OmniEmu installed. The old
    /// ones play until then.
    func updateInstalled(_ cores: [LibretroCoreID]) async
    /// Why the last download failed; nil when it did not, or while another
    /// one runs.
    func failure(of core: LibretroCoreID) -> String?
    func isInstalling(_ core: LibretroCoreID) -> Bool
    /// Runs `handler` whenever a download starts or ends.
    func addObserver(_ handler: @escaping @MainActor () -> Void)
}

/// Downloads each core from its source. A newer build of libretro's never
/// replaces an installed core, so a game that works keeps working; deleting the
/// file fetches the current one. A build of ours replaces libretro's and older
/// ones of ours: a file beside the core tells which build OmniEmu installed. A
/// core without one may be the user's, so a copy goes to the folder "Replaced".
@MainActor
final class LibretroCoreStoreImpl: LibretroCoreStore {
    private let directory: URL
    private let systemDirectory: URL
    private let files: FileSystem & FileRelocating
    private let downloader: FileDownloading
    private let extractor: ZipExtracting
    private let builds: CoreBuildKnowing
    private let timing: CoreReplacementTiming
    private let notes: CoreBuildNotes
    private var downloads: Set<LibretroCoreID> = []
    private var failures: [LibretroCoreID: String] = [:]
    private var observers: [@MainActor () -> Void] = []

    convenience init(
        folders: LibretroPlayerFolders,
        files: FileSystem & FileRelocating,
        downloader: FileDownloading,
        extractor: ZipExtracting,
        builds: CoreBuildKnowing,
        timing: CoreReplacementTiming
    ) {
        self.init(
            directory: folders.cores, systemDirectory: folders.system,
            files: files, downloader: downloader, extractor: extractor, builds: builds, timing: timing
        )
    }

    init(
        directory: URL,
        systemDirectory: URL,
        files: FileSystem & FileRelocating,
        downloader: FileDownloading,
        extractor: ZipExtracting,
        builds: CoreBuildKnowing,
        timing: CoreReplacementTiming
    ) {
        self.directory = directory
        self.systemDirectory = systemDirectory
        self.files = files
        self.downloader = downloader
        self.extractor = extractor
        self.builds = builds
        self.timing = timing
        notes = CoreBuildNotes(directory: directory, files: files)
    }

    /// - Parameter build: For one of our own cores.
    nonisolated static func downloadURL(for core: LibretroCoreID, build: LibretroCoreBuild?) -> URL? {
        core.source.flatMap { build?.download.url ?? $0.url(of: core) }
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
        return notes.isOlder(core, than: release)
    }

    func failure(of core: LibretroCoreID) -> String? { failures[core] }

    func isInstalling(_ core: LibretroCoreID) -> Bool { downloads.contains(core) }

    func addObserver(_ handler: @escaping @MainActor () -> Void) { observers.append(handler) }

    private func notifyObservers() { observers.forEach { $0() } }

    func install(_ core: LibretroCoreID) {
        let build = builds.newestBuild(of: core)
        guard installedCore(core) == nil || build.map({ notes.isOlder(core, than: $0) }) == true else { return }
        fetch(core, build: build)
    }

    func updateInstalled(_ cores: [LibretroCoreID]) async {
        let known = cores.compactMap { core in
            builds.newestBuild(of: core).map { (core: core, build: $0, file: file(for: core)) }
        }
        let outdated = await BackgroundDiskWork.value { [files, notes] in
            known.filter { files.fileExists(atPath: $0.file.path) && notes.isOlder($0.core, than: $0.build) }
        }
        for item in outdated { fetch(item.core, build: item.build) }
    }

    private func fetch(_ core: LibretroCoreID, build: LibretroCoreBuild?) {
        guard !downloads.contains(core), let url = Self.downloadURL(for: core, build: build) else { return }
        downloads.insert(core)
        failures[core] = nil
        notifyObservers()
        let destination = file(for: core)
        let downloader = self.downloader(for: build)
        let download = download(url, member: core.fileName, with: downloader)
        // The core comes last: once it is there, everything is.
        let support = core.supportFolder.flatMap { folder in
            Self.supportURL(archive: core.supportArchive ?? folder).map {
                (download: self.download($0, member: "\(folder)/*", with: self.downloader),
                 destination: systemDirectory.appendingPathComponent(folder, isDirectory: true))
            }
        }
        let waiting = incoming.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let libraries = (core.librariesFolder ?? build?.librariesFolder).map {
            (download: self.download(url, member: "\($0)/*", with: downloader),
             move: Move(from: waiting.appendingPathComponent($0, isDirectory: true), to: directory.appendingPathComponent($0, isDirectory: true)))
        }
        let replacement = Replacement(isAllowed: build != nil, keepingOldIn: notes.exists(for: core) ? nil : replaced, timing: timing)
        Task {
            defer { try? files.removeItem(at: waiting) }
            do {
                if let support, !files.fileExists(atPath: support.destination.path) {
                    try await Self.fetchFolder(support.download, to: support.destination, on: files)
                }
                // Kept aside until the core is there too, as they go together.
                if let libraries { try await Self.fetchFolder(libraries.download, to: libraries.move.from, on: files) }
                try await Self.fetch(download, to: destination, after: libraries?.move, replacing: replacement, on: files)
                if let build { try notes.write(build, for: core) } else { try notes.remove(for: core) }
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

    private var replaced: URL { directory.appendingPathComponent("Replaced", isDirectory: true) }
    private var incoming: URL { directory.appendingPathComponent(".incoming", isDirectory: true) }

    /// Our own builds are not notarized: their checksums vouch for them.
    private func downloader(for build: LibretroCoreBuild?) -> FileDownloading {
        build.map { PinnedDownloaderImpl(pinned: $0.download, downloader: downloader, files: files) } ?? downloader
    }

    private struct Replacement: Sendable {
        let isAllowed: Bool
        /// Nil when the old core is known to be a build of ours.
        let keepingOldIn: URL?
        let timing: CoreReplacementTiming

        func keep(_ old: URL, on disk: FileSystem & FileRelocating) throws {
            guard let keepingOldIn else { return }
            try disk.createDirectory(at: keepingOldIn, withIntermediateDirectories: true)
            let copy = keepingOldIn.appendingPathComponent(old.lastPathComponent)
            if disk.fileExists(atPath: copy.path) { try disk.removeItem(at: copy) }
            try disk.copyItem(at: old, to: copy)
        }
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
        _ download: ZippedDatabaseDownload, to destination: URL, after libraries: Move?, replacing: Replacement,
        on disk: FileSystem & FileRelocating
    ) async throws {
        try await download.withExtractedFile { file in
            // Another store may have finished the same core first.
            let isThere = disk.fileExists(atPath: destination.path)
            guard replacing.isAllowed || !isThere else { return }
            // A running game may still load from the old build's folder.
            if isThere {
                await replacing.timing.waitUntilNoGameRuns()
                try replacing.keep(destination, on: disk)
            }
            try libraries?.run(on: disk)
            try Move(from: file, to: destination).run(on: disk)
        }
    }

    private func file(for core: LibretroCoreID) -> URL {
        directory.appendingPathComponent(core.fileName)
    }
}
