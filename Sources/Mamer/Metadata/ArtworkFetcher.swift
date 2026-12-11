import Foundation

extension Notification.Name {
    /// Posted (on the main thread) when a game's artwork changed on disk.
    static let artworkDownloaded = Notification.Name("MamerArtworkDownloaded")
}

/// What one image request came to.
enum ArtworkDownload: Equatable {
    case image(Data)
    /// No such image (or an error page served as HTTP 200): permanent.
    case absent
    /// The host could not answer now (offline, rate limited, ...).
    case transient(String)

    init(_ response: HTTPResponse) {
        switch response {
        case .ok(let data) where ImageFormat.detect(data) != nil: self = .image(data)
        case .ok, .status(404): self = .absent
        case .status(let code): self = .transient("HTTP \(code)")
        case .failed(let message): self = .transient(message)
        }
    }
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
    /// Told as each game of a reported batch starts and finishes.
    private let progress: (any MetadataWorkReporting)?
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
        onSaved: (@Sendable (String, String) async -> Void)? = nil,
        progress: (any MetadataWorkReporting)? = nil
    ) {
        self.agents = agents
        self.http = http
        self.resolver = resolver
        self.store = ArtworkFileStore(directory: paths.downloadedArtworkDirectory, fs: fs)
        self.onSaved = onSaved
        self.progress = progress
    }

    /// Enqueues downloads for every game that has no local artwork yet.
    /// Returns immediately; the batch runs after any earlier batch finishes.
    /// Each game is reported to `progress` as it starts and finishes.
    func fetchMissing(for requests: [ArtworkRequest]) {
        enqueue { fetcher in
            for request in requests {
                await fetcher.reporting(request.game.id) {
                    await fetcher.downloadIfMissing(request)
                }
            }
        }
    }

    /// The requests `fetchMissing` would download for now: no local
    /// artwork, and not already known to have none.
    func needingDownload(_ requests: [ArtworkRequest]) -> [ArtworkRequest] {
        requests.filter(needsDownload)
    }

    /// Downloads the game's artwork again, replacing a downloaded image.
    /// The old image stays when no agent has one. `reportsProgress` tells
    /// `progress` about it, for a refresh queued there.
    func refresh(_ request: ArtworkRequest, reportsProgress: Bool = false) {
        refresh([request], reportsProgress: reportsProgress)
    }

    /// Downloads several games' artwork again, in order, as one job.
    func refresh(_ requests: [ArtworkRequest], reportsProgress: Bool = false) {
        enqueue { fetcher in
            for request in requests {
                await fetcher.forgetFailure(of: request.game)
                if reportsProgress {
                    await fetcher.reporting(request.game.id) { await fetcher.download(request) }
                } else {
                    await fetcher.download(request)
                }
            }
        }
    }

    private func reporting(_ gameID: String, _ work: () async -> Void) async {
        await progress?.begin(gameID, stage: .artwork)
        await work()
        await progress?.finish(gameID, stage: .artwork)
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
        guard needsDownload(request) else { return }
        await download(request)
    }

    private func needsDownload(_ request: ArtworkRequest) -> Bool {
        let game = request.game
        guard !game.isBios else { return false } // bios roms have no artwork
        guard !failed.contains(game.id) else { return false }
        return resolver?.url(emulatorID: game.emulatorID, shortName: game.shortName) == nil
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
        for (agent, candidate) in Self.attempts(for: request, agents: selected, query: query) {
            switch ArtworkDownload(await http.get(candidate.url)) {
            case .image(let data):
                if await save(data, for: game) {
                    NSLog("Artwork: %@ for game %@ from %@", candidate.kind.rawValue, game.id, agent.id)
                    return
                }
                sawTransientFailure = true
            case .absent:
                continue
            case .transient(let reason):
                NSLog("Artwork: %@ failed for game %@: %@", agent.id, game.id, reason)
                sawTransientFailure = true
            }
        }
        if !sawTransientFailure {
            NSLog("Artwork: no source has an image for game %@", game.id)
            failed.insert(game.id)
        }
    }

    /// Every image URL to try, in order. Normally each agent's own order
    /// (snaps first, the grid's look); for a matched game, the kinds in
    /// `ArtworkKind.matchedPriority` across the selected agents.
    static func attempts(
        for request: ArtworkRequest,
        agents: [ArtworkAgent],
        query: AgentQuery
    ) -> [(agent: ArtworkAgent, candidate: ArtworkCandidate)] {
        let pairs = agents.flatMap { agent in agent.artworkCandidates(for: query).map { (agent: agent, candidate: $0) } }
        guard request.matchName != nil else { return pairs }
        return ArtworkKind.ordered(pairs, by: ArtworkKind.matchedPriority, kind: \.candidate.kind)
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
