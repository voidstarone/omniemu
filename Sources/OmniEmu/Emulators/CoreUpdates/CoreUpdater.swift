import Foundation

/// Keeps the cores up to date between versions of OmniEmu.
@MainActor
protocol CoreUpdateChecking: AnyObject {
    /// Looks now and then once a day, as the user's settings have it.
    func start(respecting activity: PlayActivity)
    /// Looks at the user's request.
    func check()
}

/// When a core may make way for a newer build.
@MainActor
protocol CoreReplacementTiming: AnyObject, Sendable {
    func waitUntilNoGameRuns() async
}

@MainActor
final class CoreReplacementTimingImpl: CoreReplacementTiming {
    /// Held weakly: the app delegate, which owns what owns this.
    weak var activity: PlayActivity?

    func waitUntilNoGameRuns() async {
        guard let activity else { return }
        await withCheckedContinuation { continuation in
            activity.whenNoGameRuns { continuation.resume() }
        }
    }
}

@MainActor
final class CoreUpdaterImpl: CoreUpdateChecking {
    private let cores: [LibretroCoreID]
    private let list: CoreBuildListFetching
    private let catalog: CoreBuildCatalogImpl
    private let timing: CoreReplacementTimingImpl
    private let clock: any Clock<Duration>
    private let stores: () -> [LibretroCoreStore]
    private let checksAutomatically: () -> Bool
    private var schedule: Task<Void, Never>?

    /// - Parameter stores: Every folder of cores in use.
    init(
        cores: [LibretroCoreID],
        list: CoreBuildListFetching,
        catalog: CoreBuildCatalogImpl,
        timing: CoreReplacementTimingImpl,
        clock: any Clock<Duration>,
        stores: @escaping () -> [LibretroCoreStore],
        checksAutomatically: @escaping () -> Bool
    ) {
        self.cores = cores
        self.list = list
        self.catalog = catalog
        self.timing = timing
        self.clock = clock
        self.stores = stores
        self.checksAutomatically = checksAutomatically
    }

    deinit { schedule?.cancel() }

    func start(respecting activity: PlayActivity) {
        timing.activity = activity
        schedule?.cancel()
        schedule = Task { [weak self, clock] in
            while !Task.isCancelled {
                if self?.checksAutomatically() == true { await self?.update() }
                do { try await clock.sleep(for: .seconds(24 * 60 * 60)) } catch { return }
            }
        }
    }

    func check() {
        Task { await update() }
    }

    func update() async {
        guard let published = await list.fetch() else { return }
        catalog.take(published)
        for store in stores() { await store.updateInstalled(cores) }
    }
}
