import Foundation

/// One game to look up, with what is already known about it.
struct InfoRequest: Sendable {
    let game: GameDefinition
    /// Look the game up under this name instead (Get Info "Match as").
    var matchName: String?
    /// The title of the entry Find Match chose.
    var matchedTitle: String?
    /// Agents whose answer is already stored; they are not asked again.
    var answeredAgentIDs: Set<String> = []
}

/// Asks every enabled info agent about games it has not answered for yet
/// and hands the answers over in batches. One request at a time, with a
/// pause between them, to stay polite to the remote hosts.
actor GameInfoFetcher {
    private let agents: [InfoAgent]
    private let pause: Duration
    private let batchSize: Int
    private let deliver: @Sendable ([FetchedMetadataRecord]) async -> Void
    /// Told as each game of a reported batch starts and finishes.
    private let progress: (any MetadataWorkReporting)?
    /// "gameID|agentID" pairs asked this session, whatever the outcome: a
    /// failing host is retried at the next launch, not in a loop.
    private var asked: Set<String> = []
    private var chain: Task<Void, Never>?

    init(
        agents: [InfoAgent],
        pause: Duration = .milliseconds(200),
        batchSize: Int = 50,
        deliver: @escaping @Sendable ([FetchedMetadataRecord]) async -> Void,
        progress: (any MetadataWorkReporting)? = nil
    ) {
        self.agents = agents
        self.pause = pause
        self.batchSize = max(1, batchSize)
        self.deliver = deliver
        self.progress = progress
    }

    /// Enqueues lookups for what is not answered yet. Returns immediately.
    /// Each game is reported to `progress` as it starts and finishes.
    func fetchMissing(for requests: [InfoRequest]) {
        enqueue(requests, force: false, reportsProgress: true)
    }

    /// The requests `fetchMissing` would ask some agent about now.
    func needingLookup(_ requests: [InfoRequest]) -> [InfoRequest] {
        requests.filter { request in
            agents.contains { agent in
                agent.supports(request.game)
                    && !request.answeredAgentIDs.contains(agent.id)
                    && !asked.contains("\(request.game.id)|\(agent.id)")
            }
        }
    }

    /// Asks again about one game, replacing stored answers.
    /// `reportsProgress` tells `progress` about it, for a refresh queued
    /// there.
    func refresh(_ request: InfoRequest, reportsProgress: Bool = false) {
        refresh([request], reportsProgress: reportsProgress)
    }

    /// Asks again about several games in one run, so their answers are
    /// delivered in batches rather than one library reload per game.
    func refresh(_ requests: [InfoRequest], reportsProgress: Bool = false) {
        enqueue(requests, force: true, reportsProgress: reportsProgress)
    }

    /// Lets the next `fetchMissing` retry lookups that failed this session.
    func forgetAsked() {
        asked.removeAll()
    }

    /// Returns once everything enqueued so far has run.
    func waitUntilIdle() async {
        await chain?.value
    }

    private func enqueue(_ requests: [InfoRequest], force: Bool, reportsProgress: Bool) {
        let previous = chain
        chain = Task { [weak self] in
            _ = await previous?.value
            await self?.run(requests, force: force, reportsProgress: reportsProgress)
        }
    }

    private func run(_ requests: [InfoRequest], force: Bool, reportsProgress: Bool) async {
        var pending: [FetchedMetadataRecord] = []
        let progress = reportsProgress ? progress : nil
        for request in requests {
            let game = request.game
            await progress?.begin(game.id, stage: .info)
            let query = AgentQuery(game: game, matchName: request.matchName, matchedTitle: request.matchedTitle)
            for agent in agents where agent.supports(game) {
                let key = "\(game.id)|\(agent.id)"
                if !force, request.answeredAgentIDs.contains(agent.id) || asked.contains(key) {
                    continue
                }
                asked.insert(key)
                switch await agent.info(for: query) {
                case .found(let metadata):
                    pending.append(FetchedMetadataRecord(gameID: game.id, agentID: agent.id, metadata: metadata))
                case .notFound:
                    pending.append(FetchedMetadataRecord(gameID: game.id, agentID: agent.id, metadata: GameMetadata()))
                case .failed(let message):
                    NSLog("Metadata: %@ failed for game %@: %@", agent.id, game.id, message)
                }
                if pending.count >= batchSize {
                    await deliver(pending)
                    pending = []
                }
                try? await Task.sleep(for: pause)
            }
            // Answers still go out in batches (each delivery refreshes
            // the library); the game is done once its agents answered.
            await progress?.finish(game.id, stage: .info)
        }
        if !pending.isEmpty {
            await deliver(pending)
        }
    }
}
