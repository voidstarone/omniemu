import AppKit

/// Something kept in memory only to save reading it again.
protocol MemoryCache: Sendable {
    /// Lets go of everything that can be read again when it is needed.
    func emptyMemory() async
}

/// A screen full of pictures that nobody may be looking at.
@MainActor
protocol PictureScreen: AnyObject {
    /// Whether any part of its window can be seen.
    var isOnScreen: Bool { get }
    func dropPictures()
    /// Loads the dropped pictures again.
    func restorePictures()
}

/// Makes room for the running game.
@MainActor
protocol GameMemoryRelieving: AnyObject {
    func gameDidStart()
    func gameEnded()
}

/// Once a game has run for a while, empties the caches and drops the
/// pictures of every screen the game hides. A screen that comes into sight
/// gets its pictures back, and so do all of them when the game ends.
@MainActor
final class GameMemoryReliefImpl: GameMemoryRelieving {
    private let screens: [any PictureScreen]
    private let caches: [any MemoryCache]
    private let delay: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let notifications: NotificationCenter
    private var wait: Task<Void, Never>?
    private var sightObserver: (any NSObjectProtocol)?
    private var dropped: Set<ObjectIdentifier> = []

    init(
        screens: [any PictureScreen],
        caches: [any MemoryCache],
        delay: Duration = .seconds(30),
        sleep: @escaping @Sendable (Duration) async throws -> Void,
        notifications: NotificationCenter
    ) {
        self.screens = screens
        self.caches = caches
        self.delay = delay
        self.sleep = sleep
        self.notifications = notifications
    }

    func gameDidStart() {
        gameEnded()
        wait = Task { [weak self, sleep, delay] in
            guard (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
            await self?.relieve()
        }
    }

    func gameEnded() {
        wait?.cancel()
        wait = nil
        sightObserver.map(notifications.removeObserver)
        sightObserver = nil
        for screen in screens where dropped.contains(ObjectIdentifier(screen)) { screen.restorePictures() }
        dropped = []
    }

    private func relieve() async {
        sightObserver = notifications.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sightChanged() }
        }
        followSight()
        await emptyCaches()
    }

    private func sightChanged() {
        guard followSight() else { return }
        Task { await emptyCaches() }
    }

    /// True when a screen dropped its pictures.
    @discardableResult
    private func followSight() -> Bool {
        var hasDropped = false
        for screen in screens {
            let id = ObjectIdentifier(screen)
            if screen.isOnScreen {
                if dropped.remove(id) != nil { screen.restorePictures() }
            } else if dropped.insert(id).inserted {
                screen.dropPictures()
                hasDropped = true
            }
        }
        return hasDropped
    }

    /// After the screens: a picture is gone once neither holds it.
    private func emptyCaches() async {
        for cache in caches { await cache.emptyMemory() }
    }
}
