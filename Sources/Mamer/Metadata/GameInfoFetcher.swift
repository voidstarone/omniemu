import Foundation

/// One game to look up, with what is already known about it.
struct InfoRequest: Sendable {
    let game: GameDefinition
    /// Look the game up under this name instead (Get Info "Match as").
    var matchName: String?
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
    /// "gameID|agentID" pairs asked this session, whatever the outcome: a
    /// failing host is retried at the next launch, not in a loop.
    private var asked: Set<String> = []
    private var chain: Task<Void, Never>?

    init(
        agents: [InfoAgent],
        pause: Duration = .milliseconds(200),
        batchSize: Int = 50,
        deliver: @escaping @Sendable ([FetchedMetadataRecord]) async -> Void
    ) {
        self.agents = agents
        self.pause = pause
        self.batchSize = max(1, batchSize)
        self.deliver = deliver
    }

    /// Enqueues lookups for what is not answered yet. Returns immediately.
    func fetchMissing(for requests: [InfoRequest]) {
        enqueue(requests, force: false)
    }

    /// Asks again about one game, replacing stored answers.
    func refresh(_ request: InfoRequest) {
        enqueue([request], force: true)
    }

    /// Lets the next `fetchMissing` retry lookups that failed this session.
    func forgetAsked() {
        asked.removeAll()
    }

    /// Returns once everything enqueued so far has run.
    func waitUntilIdle() async {
        await chain?.value
    }

    private func enqueue(_ requests: [InfoRequest], force: Bool) {
        let previous = chain
        chain = Task { [weak self] in
            _ = await previous?.value
            await self?.run(requests, force: force)
        }
    }

    private func run(_ requests: [InfoRequest], force: Bool) async {
        var pending: [FetchedMetadataRecord] = []
        for request in requests {
            let game = request.game
            let query = AgentQuery(game: game, matchName: request.matchName)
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
        }
        if !pending.isEmpty {
            await deliver(pending)
        }
    }
}
