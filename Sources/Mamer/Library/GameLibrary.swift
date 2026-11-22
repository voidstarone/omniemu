import Foundation

/// Owns the set of playable games across all emulator backends.
/// Aggregates `EmulatorProvider` results; only games actually present on
/// disk are ever included. Providers are loaded sequentially.
@MainActor
final class GameLibrary {
    private let providers: [EmulatorProvider]
    private let favorites: FavoriteStore
    /// Get Info overrides; applied in memory only, over the scanned metadata.
    let infoOverrides: GameInfoOverridesStore
    private let paths: AppPaths
    private let fs: FileSystem
    /// Consoles the configured emulators can produce, independent of scan
    /// results; listed in the sidebar even with zero scanned games.
    private let configuredConsoles: [ConsoleCatalog.Console]

    private var libraryCacheURL: URL {
        paths.cacheDirectory.appendingPathComponent("library.json")
    }

    /// Provider output plus favorite flags; what the cache persists. Info
    /// overrides are layered on top in memory so clearing an override
    /// restores the metadata value without a rescan.
    private var baseEntries: [GameDefinition] = []
    private(set) var entries: [GameDefinition] = []
    private(set) var isScanning = false
    private var observers = ObserverRegistry<Void>()
    private static let scanTimeout: TimeInterval = 30
    private var scanGeneration = 0
    private var timeoutTask: Task<Void, Never>?

    init(
        providers: [EmulatorProvider],
        favorites: FavoriteStore,
        infoOverrides: GameInfoOverridesStore,
        paths: AppPaths = .defaultPaths(),
        fs: FileSystem = DefaultFileSystem(),
        configuredConsoles: [ConsoleCatalog.Console] = []
    ) {
        self.providers = providers
        self.favorites = favorites
        self.infoOverrides = infoOverrides
        self.paths = paths
        self.fs = fs
        self.configuredConsoles = configuredConsoles
        // Load the cached game list so the UI paints instantly; scan()
        // refreshes it afterwards.
        loadCachedEntries()
        // A favorite toggle changes FavoriteStore, not the cached entries;
        // re-apply so stars, sidebar counts and the Favorites filter update.
        favorites.addObserver { [weak self] in
            guard let self else { return }
            self.baseEntries = self.applyFavorites(self.baseEntries)
            self.refreshEntries()
            self.notifyObservers()
        }
        // A Get Info edit changes the effective metadata; re-apply so the
        // grid, facet counts and filters update immediately.
        infoOverrides.addObserver { [weak self] in
            guard let self else { return }
            self.refreshEntries()
            self.notifyObservers()
        }
    }

    /// Layers the Get Info overrides over the base entries.
    private func refreshEntries() {
        entries = baseEntries.map { $0.applying(infoOverrides.overrides(for: $0.id)) }
    }

    private func loadCachedEntries() {
        guard fs.fileExists(atPath: libraryCacheURL.path) else { return }
        do {
            let data = try fs.readData(from: libraryCacheURL)
            do {
                let cached = try JSONDecoder().decode([GameDefinition].self, from: data)
                let mounted = fs.mountedVolumeRoots()
                baseEntries = Self.markAvailability(applyFavorites(Self.deduped(cached)), mountedRoots: mounted)
                refreshEntries()
            } catch {
                NSLog("GameLibrary cache decode failed: %@", error.localizedDescription)
                quarantineCache(data: data)
            }
        } catch {
            NSLog("GameLibrary cache read failed: %@", error.localizedDescription)
            quarantineCache(data: nil)
        }
    }

    /// Copies an unreadable/corrupt cache aside so the next scan cannot
    /// silently overwrite it with a fresh library.
    private func quarantineCache(data: Data?) {
        CorruptFileQuarantine.quarantine(fileAt: libraryCacheURL, data: data, fs: fs)
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        observers.add(handler)
    }

    func removeObserver(_ token: UUID) {
        observers.remove(token)
    }

    private func notifyObservers() {
        observers.notify(())
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        scanGeneration += 1
        let generation = scanGeneration
        notifyObservers()
        scheduleTimeout(generation: generation)
        loadNext(providerIndex: 0, accumulated: [], generation: generation)
    }

    /// Guards against a provider that never calls its completion: without a
    /// timeout `isScanning` would stay set and block every later scan.
    private func scheduleTimeout(generation: Int) {
        timeoutTask?.cancel()
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.scanTimeout))
            guard !Task.isCancelled, let self,
                  self.isScanning, self.scanGeneration == generation else { return }
            NSLog("GameLibrary scan timed out after \(Int(Self.scanTimeout)) seconds")
            self.isScanning = false
            self.timeoutTask = nil
            self.notifyObservers()
        }
    }

    private func loadNext(providerIndex: Int, accumulated: [GameDefinition], generation: Int) {
        guard isScanning, generation == scanGeneration else { return }
        guard providerIndex < providers.count else {
            timeoutTask?.cancel()
            timeoutTask = nil
            var merged = applyFavorites(Self.deduped(accumulated))
            let dropped = accumulated.count - merged.count
            if dropped > 0 {
                NSLog("GameLibrary dropped %d duplicate entries", dropped)
            }
            // Cached entries on volumes that are still disconnected survive
            // the scan: they keep listing (greyed, unlaunchable) instead of
            // vanishing until the drive comes back. Fresh scan results win
            // when a volume is mounted, so a reconnected drive replaces the
            // stale entries.
            let mounted = fs.mountedVolumeRoots()
            let freshIDs = Set(merged.map(\.id))
            let stale = baseEntries.filter { entry in
                guard !freshIDs.contains(entry.id) else { return false }
                guard let root = LibraryVolumeTracker.volumeRoot(entry.mediaURL.path) else { return false }
                return !mounted.contains(root)
            }
            merged += stale
            merged = Self.markAvailability(merged, mountedRoots: mounted)
            merged.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            baseEntries = merged
            isScanning = false
            persistCache()
            refreshEntries()
            notifyObservers()
            return
        }

        providers[providerIndex].loadGames { [weak self] games in
            guard let self, self.isScanning, self.scanGeneration == generation else { return }
            self.loadNext(providerIndex: providerIndex + 1, accumulated: accumulated + games, generation: generation)
        }
    }

    /// Drops entries whose id was already seen, keeping the first occurrence.
    /// The same rom set may legitimately be scanned twice (a set in two
    /// configured directories, or cue/bin disc pairs), but must list once.
    /// An entry whose file name matches the real set name wins over a browser
    /// duplicate like "hotd(1).zip", even when the duplicate scans first.
    nonisolated static func deduped(_ games: [GameDefinition]) -> [GameDefinition] {
        var byID: [String: GameDefinition] = [:]
        var order: [String] = []
        for game in games {
            if let existing = byID[game.id] {
                if !isExactName(existing), isExactName(game) {
                    byID[game.id] = game
                }
            } else {
                byID[game.id] = game
                order.append(game.id)
            }
        }
        return order.compactMap { byID[$0] }
    }

    private nonisolated static func isExactName(_ game: GameDefinition) -> Bool {
        game.mediaURL.deletingPathExtension().lastPathComponent == game.shortName
    }

    private func applyFavorites(_ games: [GameDefinition]) -> [GameDefinition] {
        var result = games
        let favNames = favorites.names
        for i in result.indices {
            result[i].isFavorite = favNames.contains(result[i].id)
        }
        return result
    }

    /// Marks games whose media sits on an unmounted volume as unavailable.
    /// Local paths and mounted volumes stay available. Pure and static so
    /// tests can drive it without a scan or a real filesystem.
    nonisolated static func markAvailability(
        _ games: [GameDefinition],
        mountedRoots: Set<String>
    ) -> [GameDefinition] {
        games.map { game in
            guard let root = LibraryVolumeTracker.volumeRoot(game.mediaURL.path),
                  !mountedRoots.contains(root) else { return game }
            var copy = game
            copy.available = false
            return copy
        }
    }

    private func persistCache() {
        do {
            try fs.createDirectory(at: libraryCacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Persist base entries only; info overrides are re-applied on
            // load, so editing them never mutates the cache.
            let data = try JSONEncoder().encode(baseEntries)
            try fs.writeData(data, to: libraryCacheURL, options: .atomic)
        } catch {
            NSLog("GameLibrary cache persist failed: %@", error.localizedDescription)
        }
    }

    func launcher(for emulatorID: String) -> GameLauncher? {
        providers.first { $0.id == emulatorID }?.launcher
    }

    /// Launchers with a game process currently running, across every backend
    /// and launch path (library window or cabinet mode). Used at quit to stop
    /// emulators this app started.
    var activeLaunchers: [GameLauncher] {
        providers.map(\.launcher).filter(\.isRunning)
    }

    // MARK: - Filtering

    /// Precomputed sidebar counts. `playable` excludes BIOS rom sets, matching
    /// the general game lists; favorites and light guns count every entry.
    struct Counts: Equatable, Sendable {
        let playable: Int
        let favorites: Int
        let lightGuns: Int
    }

    var counts: Counts {
        Self.counts(for: entries)
    }

    /// Pure aggregate so the sidebar counts can be tested without a library
    /// scan or UI.
    nonisolated static func counts(for entries: [GameDefinition]) -> Counts {
        var playable = 0
        var favorites = 0
        var lightGuns = 0
        for entry in entries {
            if !entry.isBios { playable += 1 }
            if entry.isFavorite { favorites += 1 }
            if entry.isLightGun { lightGuns += 1 }
        }
        return Counts(playable: playable, favorites: favorites, lightGuns: lightGuns)
    }

    // MARK: - Facets

    /// The four filter facet stacks (console, genre, controller, decade),
    /// with per-option counts over the playable entries. Consoles are the
    /// platforms games run on, shared across emulator backends.
    var filterFacets: [FilterFacet] {
        Self.facets(for: entries, configuredConsoles: configuredConsoles)
    }

    /// Pure facet builder so the grouping rules can be tested without a
    /// library scan or UI. BIOS sets are not counted or offered. Configured
    /// consoles appear with a zero count when no games scan for them yet.
    nonisolated static func facets(
        for entries: [GameDefinition],
        configuredConsoles: [ConsoleCatalog.Console] = []
    ) -> [FilterFacet] {
        let playable = entries.filter { !$0.isBios }

        var consoleCounts: [String: Int] = [:]
        var consoleTitles: [String: String] = [:]
        var consoleOrder: [String] = []
        for entry in playable {
            consoleCounts[entry.consoleKey, default: 0] += 1
            if consoleTitles[entry.consoleKey] == nil {
                consoleTitles[entry.consoleKey] = entry.consoleTitle
                consoleOrder.append(entry.consoleKey)
            }
        }
        // Consoles that are set up but have no scanned games yet still list,
        // after the consoles that have games.
        for console in configuredConsoles where consoleCounts[console.key] == nil {
            consoleTitles[console.key] = console.title
            consoleOrder.append(console.key)
        }
        let consoleOptions = consoleOrder.map { key in
            FilterFacet.Option(id: key, title: consoleTitles[key] ?? key, count: consoleCounts[key] ?? 0)
        }

        var genreCounts: [String: Int] = [:]
        for entry in playable { genreCounts[entry.genreBucket, default: 0] += 1 }
        let genreOptions = genreCounts.map { FilterFacet.Option(id: $0.key, title: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.title < $1.title : $0.count > $1.count }

        var controllerCounts: [ControllerKind: Int] = [:]
        for entry in playable {
            for kind in entry.controllerKinds { controllerCounts[kind, default: 0] += 1 }
        }
        // Declaration order keeps the cabinet selector buckets (Light Gun,
        // Fight Stick, Gamepad) first; options without games are dropped
        // by the renderers.
        let controllerOptions = ControllerKind.allCases.compactMap { kind in
            controllerCounts[kind].map { FilterFacet.Option(id: kind.rawValue, title: kind.label, count: $0) }
        }

        var decadeCounts: [String: Int] = [:]
        for entry in playable {
            if let decade = entry.decade { decadeCounts[decade, default: 0] += 1 }
        }
        let decadeOptions = decadeCounts.map { FilterFacet.Option(id: $0.key, title: $0.key, count: $0.value) }
            .sorted { $0.id < $1.id }

        return [
            FilterFacet(name: .console, title: "Console", options: consoleOptions),
            FilterFacet(name: .genre, title: "Genre", options: genreOptions),
            FilterFacet(name: .controller, title: "Controller", options: controllerOptions),
            FilterFacet(name: .decade, title: "Decade", options: decadeOptions),
        ]
    }

    /// Applies a `FilterState` from either library screen.
    func filtered(_ filter: FilterState) -> [GameDefinition] {
        Self.filtered(entries: entries, filter: filter)
    }

    /// Applies sidebar/cabinet filters. BIOS roms stay hidden unless the
    /// state pins a specific system (the old BIOSes row path). Facet options
    /// OR within a facet and AND across facets.
    nonisolated static func filtered(entries: [GameDefinition], filter: FilterState) -> [GameDefinition] {
        var result = entries
        if filter.favoritesOnly {
            result = result.filter(\.isFavorite)
        }
        if filter.lightGunOnly {
            result = result.filter(\.isLightGun)
        }
        if let emulator = filter.emulatorID {
            result = result.filter { $0.emulatorID == emulator }
        }
        if let system = filter.systemKey {
            if system.hasSuffix(":bios") {
                result = result.filter { $0.isBios && $0.emulatorID == system.dropLast(5) }
            } else {
                result = result.filter { $0.systemKey == system }
            }
        } else {
            // General lists hide BIOS roms; only the BIOSes row shows them.
            result = result.filter { !$0.isBios }
        }
        if !filter.consoles.isEmpty {
            result = result.filter { filter.consoles.contains($0.consoleKey) }
        }
        if !filter.genres.isEmpty {
            result = result.filter { filter.genres.contains($0.genreBucket) }
        }
        if !filter.controllers.isEmpty {
            result = result.filter { !$0.controllerKinds.isDisjoint(with: filter.controllers) }
        }
        if !filter.decades.isEmpty {
            result = result.filter { $0.decade.map(filter.decades.contains) ?? false }
        }
        let query = filter.search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            result = result.filter { $0.title.localizedCaseInsensitiveContains(query) }
        }
        return result
    }
}
