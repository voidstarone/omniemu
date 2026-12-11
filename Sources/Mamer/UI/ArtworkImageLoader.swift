import AppKit

/// Shared artwork loader for grid cells. Deduplicates concurrent requests,
/// caches decoded images, and limits how many files are read/decoded at once
/// so scrolling cannot spawn one unbounded load per visible cell.
@MainActor
final class ArtworkImageLoader {
    private let resolver: ArtworkResolver
    private let limiter: ArtworkLoadLimiter
    private let cache = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    init(resolver: ArtworkResolver, maxConcurrentLoads: Int = 4) {
        self.resolver = resolver
        self.limiter = ArtworkLoadLimiter(limit: max(1, maxConcurrentLoads))
    }

    /// Drops the decoded image of a game whose artwork changed on disk.
    func forget(gameID: String) {
        cache.removeObject(forKey: gameID as NSString)
    }

    func image(for game: GameDefinition) async -> NSImage? {
        // Keyed by artwork identity, which `forget(gameID:)` callers build
        // as emulator:shortName; a dragged-in copy shares its art.
        let key = "\(game.emulatorID):\(game.shortName)"
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        if let task = inFlight[key] {
            return await task.value
        }

        let resolver = self.resolver
        let limiter = self.limiter
        let emulatorID = game.emulatorID
        let shortName = game.shortName
        let parentShortName = game.cloneOf
        let task = Task.detached(priority: .utility) { () -> NSImage? in
            await limiter.acquire()
            let image: NSImage?
            if let url = resolver.url(emulatorID: emulatorID, shortName: shortName, parentShortName: parentShortName) {
                image = NSImage(contentsOf: url)
            } else {
                image = nil
            }
            await limiter.release()
            return image
        }
        inFlight[key] = task

        let image = await task.value
        inFlight[key] = nil
        if let image {
            cache.setObject(image, forKey: key as NSString)
        }
        return image
    }
}

/// Caps concurrent artwork reads/decodes for `ArtworkImageLoader`.
private actor ArtworkLoadLimiter {
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = limit
    }

    func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            active = max(0, active - 1)
        } else {
            // Hand the slot straight to the next waiter; `active` stays at
            // the limit.
            waiters.removeFirst().resume()
        }
    }
}
