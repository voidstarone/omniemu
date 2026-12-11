import Foundation

extension Notification.Name {
    /// Posted (on the main thread) when a thumbnail download finishes.
    static let artworkDownloaded = Notification.Name("MamerArtworkDownloaded")
}

/// Downloads missing game thumbnails from libretro-thumbnails (GitHub raw)
/// into Application Support/Mamer/artwork/<emulator>/<shortName>.png.
/// One request at a time to stay polite to the remote host. An actor, so
/// the download chain and retry state are serialized without hand-rolled
/// locks or blocking semaphores.
actor ArtworkFetcher {
    private let thumbnailSystems: [String: String]
    private let paths: AppPaths
    private let fs: FileSystem
    private let resolver: ArtworkResolver?
    private let session: URLSession
    private var failed: Set<String> = []
    private var outstanding: Set<String> = []
    /// Chain of in-flight batches; each `fetchMissing` appends to it so
    /// batches run sequentially, never concurrently.
    private var chain: Task<Void, Never>?

    private static let baseURL = "https://raw.githubusercontent.com/libretro-thumbnails"

    /// Image kinds tried in order. Snaps match the current cell look; titles
    /// and boxarts fill in when a snap does not exist.
    private static let imageKinds = ["Named_Snaps", "Named_Titles", "Named_Boxarts"]

    private enum FetchOutcome {
        case success(Data)
        /// HTTP 404: the game has no thumbnail, so don't retry this session.
        case notFound
        /// Network, HTTP status or other failure worth retrying later.
        case failure(String)
    }

    init(thumbnailSystems: [String: String], resolver: ArtworkResolver? = nil, paths: AppPaths = .defaultPaths(), fs: FileSystem = DefaultFileSystem()) {
        self.thumbnailSystems = thumbnailSystems
        self.resolver = resolver
        self.paths = paths
        self.fs = fs
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    /// Enqueues downloads for every game that has no local artwork yet.
    /// Returns immediately; the batch runs after any earlier batch finishes.
    func fetchMissing(for games: [GameDefinition]) {
        let previous = chain
        chain = Task { [weak self] in
            _ = await previous?.value
            await self?.downloadMissing(games)
        }
    }

    private func downloadMissing(_ games: [GameDefinition]) async {
        for game in games {
            guard !game.isBios else { continue } // bios roms have no artwork
            guard systemDirectory(for: game) != nil else { continue }
            guard resolver?.url(emulatorID: game.emulatorID, shortName: game.shortName) == nil else { continue }
            guard !failed.contains(game.id) else { continue }
            guard !outstanding.contains(game.id) else { continue }
            outstanding.insert(game.id)
            await download(game)
            outstanding.remove(game.id)
        }
    }

    private func download(_ game: GameDefinition) async {
        guard let system = systemDirectory(for: game) else { return }
        let encodedSystem = system.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? system

        // Only a 404 for every candidate name in every image kind is
        // permanent. Network errors and failed disk writes leave the game
        // retryable for the next scan.
        var sawTransientFailure = false
        for kind in Self.imageKinds {
            for name in Self.candidateNames(for: game) {
                let encodedName = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
                guard let url = URL(string: "\(Self.baseURL)/\(encodedSystem)/master/\(kind)/\(encodedName).png") else {
                    NSLog("Artwork: invalid thumbnail URL for game %@ (name: %@)", game.id, name)
                    sawTransientFailure = true
                    continue
                }
                switch await fetch(url: url) {
                case .success(let data):
                    if !save(data, for: game) {
                        sawTransientFailure = true
                    }
                    return
                case .notFound:
                    NSLog("Artwork: no %@ (%@) for game %@", kind, name, game.id)
                case .failure(let message):
                    NSLog("Artwork: download failed for game %@ (name: %@): %@", game.id, name, message)
                    sawTransientFailure = true
                }
            }
        }
        if !sawTransientFailure {
            failed.insert(game.id)
        }
    }

    /// Where a downloaded thumbnail lands; `ArtworkResolver` probes the same
    /// path. Short names may contain a subdirectory (RetroArch uses
    /// "<console>/<label>"), so the file can sit below the emulator folder.
    nonisolated static func destinationURL(for game: GameDefinition, paths: AppPaths) -> URL {
        paths.downloadedArtworkDirectory
            .appendingPathComponent(game.emulatorID)
            .appendingPathComponent("\(game.shortName).png")
    }

    /// Stores a downloaded thumbnail and tells the resolver to forget its
    /// cached miss. Internal (not private) so tests can exercise the disk
    /// step without the network.
    @discardableResult
    func save(_ data: Data, for game: GameDefinition) -> Bool {
        do {
            let destination = Self.destinationURL(for: game, paths: paths)
            try fs.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fs.writeData(data, to: destination, options: .atomic)
            resolver?.invalidate(emulatorID: game.emulatorID, shortName: game.shortName)
            let emulatorID = game.emulatorID
            let shortName = game.shortName
            Task { @MainActor in
                NotificationCenter.default.post(
                    name: .artworkDownloaded,
                    object: nil,
                    userInfo: ["emulator": emulatorID, "name": shortName]
                )
            }
            return true
        } catch {
            NSLog("Artwork: failed to save thumbnail for game %@: %@", game.id, error.localizedDescription)
            return false
        }
    }

    private func fetch(url: URL) async -> FetchOutcome {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 404 {
                    return .notFound
                }
                if http.statusCode != 200 {
                    return .failure("HTTP \(http.statusCode)")
                }
            }
            return data.isEmpty ? .failure("empty response") : .success(data)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// libretro-thumbnails keys files by game title with several separator
    /// conventions. Try them in order; the first hit wins. Clones fall back
    /// to the parent title, whose thumbnail is far more likely to exist.
    private static func candidateNames(for game: GameDefinition) -> [String] {
        var candidates: [String] = []
        var seen = Set<String>()
        func add(_ name: String) {
            if seen.insert(name).inserted {
                candidates.append(name)
            }
        }
        func addTitleVariants(_ title: String, shortName: String) {
            guard title != shortName else { return }
            add(title)
            add(title.replacingOccurrences(of: ": ", with: "_ "))
            add(title.replacingOccurrences(of: ": ", with: " - "))
            add(title.replacingOccurrences(of: ":", with: "_"))
        }
        addTitleVariants(game.title, shortName: game.shortName)
        if let parentTitle = game.cloneOfTitle {
            addTitleVariants(parentTitle, shortName: game.cloneOf ?? game.shortName)
        }
        add(game.shortName)
        if let cloneOf = game.cloneOf {
            add(cloneOf)
        }
        return candidates
    }

    private func systemDirectory(for game: GameDefinition) -> String? {
        if let exact = thumbnailSystems[game.systemKey] {
            return exact
        }
        // Arcade games group by source file; fall back to the emulator-wide
        // entry, e.g. "mame:" -> "MAME".
        if let emulatorWide = thumbnailSystems["\(game.emulatorID):"] {
            return emulatorWide
        }
        // Console platforms resolve through the catalog, so RetroArch
        // playlists download thumbnails without config entries.
        return ConsoleCatalog.directoryName(forConsoleKey: game.consoleKey)
    }
}
