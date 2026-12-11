import Foundation

extension Notification.Name {
    /// Posted (on the main thread) when a game's artwork changed on disk.
    static let artworkDownloaded = Notification.Name("MamerArtworkDownloaded")
}

/// One game to find artwork for, with the user's per-game choices.
struct ArtworkRequest: Sendable {
    let game: GameDefinition
    /// Use only this agent for the game (Get Info "Artwork source").
    var pinnedAgentID: String?
    /// Look the game up under this name instead (Get Info "Match as").
    var matchName: String?

    init(game: GameDefinition, overrides: GameInfoOverrides = GameInfoOverrides()) {
        self.game = game
        pinnedAgentID = overrides.artworkAgentID
        matchName = overrides.matchName
    }
}

/// Downloads game artwork into Application Support/Mamer/artwork by asking
/// the artwork agents in priority order; the first image any of them has
/// wins. One request at a time to stay polite to the remote hosts. An
/// actor, so the download chain and retry state are serialized.
actor ArtworkFetcher {
    private let agents: [ArtworkAgent]
    private let http: HTTPClient
    private let store: ArtworkFileStore
    private let resolver: ArtworkResolver?
    /// Runs after an image landed on disk, with the emulator id and short
    /// name.
    private let onSaved: (@Sendable (String, String) async -> Void)?
    /// Games no agent has an image for; not asked again this session.
    private var failed: Set<String> = []
    /// Chain of in-flight batches; each call appends to it so batches run
    /// sequentially, never concurrently.
    private var chain: Task<Void, Never>?

    /// `agents` are the enabled artwork agents, highest priority first.
    init(
        agents: [ArtworkAgent],
        http: HTTPClient = URLSessionHTTPClientImpl(),
        resolver: ArtworkResolver? = nil,
        paths: AppPaths = .defaultPaths(),
        fs: FileSystem = DefaultFileSystem(),
        onSaved: (@Sendable (String, String) async -> Void)? = nil
    ) {
        self.agents = agents
        self.http = http
        self.resolver = resolver
        self.store = ArtworkFileStore(directory: paths.downloadedArtworkDirectory, fs: fs)
        self.onSaved = onSaved
    }

    /// Enqueues downloads for every game that has no local artwork yet.
    /// Returns immediately; the batch runs after any earlier batch finishes.
    func fetchMissing(for requests: [ArtworkRequest]) {
        enqueue { fetcher in
            for request in requests {
                await fetcher.downloadIfMissing(request)
            }
        }
    }

    /// Downloads the game's artwork again, replacing a downloaded image.
    /// The old image stays when no agent has one.
    func refresh(_ request: ArtworkRequest) {
        enqueue { fetcher in
            await fetcher.forgetFailure(of: request.game)
            await fetcher.download(request)
        }
    }

    /// Lets the next `fetchMissing` ask again about games no agent had an
    /// image for.
    func forgetFailures() {
        failed.removeAll()
    }

    /// Returns once everything enqueued so far has run.
    func waitUntilIdle() async {
        await chain?.value
    }

    private func enqueue(_ work: @escaping @Sendable (ArtworkFetcher) async -> Void) {
        let previous = chain
        chain = Task { [weak self] in
            _ = await previous?.value
            guard let self else { return }
            await work(self)
        }
    }

    private func forgetFailure(of game: GameDefinition) {
        failed.remove(game.id)
    }

    private func downloadIfMissing(_ request: ArtworkRequest) async {
        let game = request.game
        guard !game.isBios else { return } // bios roms have no artwork
        guard !failed.contains(game.id) else { return }
        guard resolver?.url(emulatorID: game.emulatorID, shortName: game.shortName) == nil else { return }
        await download(request)
    }

    private func download(_ request: ArtworkRequest) async {
        let game = request.game
        let selected = ArtworkAgentSelection.agents(for: request, from: agents)
        guard !selected.isEmpty else { return }
        let query = AgentQuery(game: game, matchName: request.matchName)

        // Only "no image" from every candidate of every agent is permanent.
        // Network errors and failed disk writes leave the game retryable
        // for the next scan.
        var sawTransientFailure = false
        for agent in selected {
            for candidate in agent.artworkCandidates(for: query) {
                switch await http.get(candidate.url) {
                case .ok(let data) where ImageFormat.detect(data) != nil:
                    if await save(data, for: game) {
                        NSLog("Artwork: %@ for game %@ from %@", candidate.kind.rawValue, game.id, agent.id)
                        return
                    }
                    sawTransientFailure = true
                case .ok, .status(404):
                    continue // no such image (or an error page served as 200)
                case .status(let code):
                    NSLog("Artwork: %@ answered HTTP %d for game %@", agent.id, code, game.id)
                    sawTransientFailure = true
                case .failed(let message):
                    NSLog("Artwork: %@ failed for game %@: %@", agent.id, game.id, message)
                    sawTransientFailure = true
                }
            }
        }
        if !sawTransientFailure {
            NSLog("Artwork: no source has an image for game %@", game.id)
            failed.insert(game.id)
        }
    }

    /// Stores a downloaded image and tells the resolver to forget its
    /// cached miss. Internal (not private) so tests can exercise the disk
    /// step without the network.
    @discardableResult
    func save(_ data: Data, for game: GameDefinition) async -> Bool {
        do {
            try store.write(data, emulatorID: game.emulatorID, shortName: game.shortName)
        } catch {
            NSLog("Artwork: failed to save image for game %@: %@", game.id, error.localizedDescription)
            return false
        }
        resolver?.invalidate(emulatorID: game.emulatorID, shortName: game.shortName)
        await onSaved?(game.emulatorID, game.shortName)
        return true
    }
}
