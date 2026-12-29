import AppKit

/// Shared artwork loader for grid cells. Deduplicates concurrent requests,
/// caches decoded images, and limits how many files are read/decoded at once
/// so scrolling cannot spawn one unbounded load per visible cell.
@MainActor
final class ArtworkImageLoader {
    private var resolver: ArtworkResolver
    /// Counts resolvers, so a load the old one started is not kept.
    private var generation = 0
    private let limiter: ArtworkLoadLimiter
    private let cache = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    init(resolver: ArtworkResolver, maxConcurrentLoads: Int = 4) {
        self.resolver = resolver
        self.limiter = ArtworkLoadLimiter(limit: max(1, maxConcurrentLoads))
    }

    /// Looks artwork up in other folders from now on.
    func use(_ resolver: ArtworkResolver) {
        self.resolver = resolver
        generation += 1
        cache.removeAllObjects()
        inFlight = [:]
    }

    /// Drops what is remembered of a game whose artwork changed on disk.
    func artworkChanged(emulatorID: String, shortName: String) {
        resolver.invalidate(emulatorID: emulatorID, shortName: shortName)
        cache.removeObject(forKey: "\(emulatorID):\(shortName)" as NSString)
    }

    func image(for game: GameDefinition) async -> NSImage? {
        // Keyed by artwork identity: a dragged-in copy shares its art.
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
        let started = generation

        let image = await task.value
        guard started == generation else { return await self.image(for: game) }
        inFlight[key] = nil
        if let image {
            cache.setObject(image, forKey: key as NSString)
        }
        return image
    }
}

extension ArtworkImageLoader: MemoryCache {
    func emptyMemory() { cache.removeAllObjects() }
}

/// Caps concurrent artwork reads/decodes.
actor ArtworkLoadLimiter {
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
