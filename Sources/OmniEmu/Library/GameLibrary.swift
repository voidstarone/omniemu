import Foundation

/// Owns the set of playable games across all emulator backends.
/// Aggregates `EmulatorProvider` results; only games actually present on
/// disk are ever included. Providers are loaded sequentially.
///
/// This is the facade the UI talks to. The cache file, the merge rules and
/// the filtering rules live in `LibraryRepository`, `LibraryScanMerger` and
/// `LibraryFilter`; this class sequences the providers and publishes.
@MainActor
final class GameLibrary {
    typealias Counts = LibraryCounts

    private var providers: [EmulatorProvider]
    /// Launchers of replaced providers whose game was still running.
    private var retiredLaunchers: [GameLauncher] = []
    private let favorites: FavoriteStore
    /// Get Info overrides; applied in memory only, over the scanned metadata.
    let infoOverrides: GameInfoOverridesStore
    /// What the info agents found; fills fields the emulator left empty.
    private let fetchedMetadata: FetchedMetadataStore?
    /// Files the user dragged in; the providers list them, the library
    /// marks them so they stay out of the duplicate grouping.
    private let manualMedia: ManualMediaStore?
    /// Games the user removed while their files stayed.
    private let removedGames: RemovedGameStore?
    private let repository: LibraryRepository
    private let fs: FileSystem & VolumeListing & FileDescribing
    /// Consoles the configured emulators can produce, independent of scan
    /// results; listed in the sidebar even with zero scanned games.
    private var configuredConsoles: [ConsoleCatalog.Console]
    /// A provider that never calls its completion must not keep a scan
    /// open forever; after this long the scan finishes with what it has.
    private let scanTimeout: TimeInterval
    private var consoleEmulators: ConsoleEmulatorSelection
    var emulatorSelection: ConsoleEmulatorSelection { consoleEmulators }
    /// What the consoles are called on screen.
    var consoleNames: ConsoleNames {
        didSet {
            guard consoleNames != oldValue else { return }
            refreshEntries()
            notifyObservers()
        }
    }

    /// The consoles the user wants to see; nil for all. The games of others
    /// stay in `entries`, so scans, metadata and file checks go on covering
    /// them.
    var shownConsoles: Set<String>? {
        didSet {
            guard shownConsoles != oldValue else { return }
            refreshShownEntries()
            notifyObservers()
        }
    }

    nonisolated static let defaultScanTimeout: TimeInterval = 30

    /// Provider output plus favorite flags; what the cache persists. Info
    /// overrides are layered on top in memory so clearing an override
    /// restores the metadata value without a rescan.
    private var baseEntries: [GameDefinition] = []
    /// Every game, also those of consoles that are not shown.
    private(set) var entries: [GameDefinition] = []
    /// The games the user gets to see.
    private(set) var shownEntries: [GameDefinition] = []
    /// Present exactly while a scan is running.
    private var scanState: LibraryScanState?
    /// The providers the running scan loads, in order.
    private var scanProviders: [EmulatorProvider] = []
    /// Providers asked to rescan while a scan was running; scanned as soon
    /// as it ends. Nil when no rescan is waiting; empty set means all.
    private var pendingRescan: Set<String>?
    /// What the last scan ended without. Their games may still arrive.
    private var overdue: OverdueProviders?
    private var observers = ObserverRegistry<Void>()
    /// Told after a scan which games came from another emulator.
    var dataCarriers: [GameDataCarrying] = []
    /// Called after a scan with the games it found for the first time; one
    /// that only changed emulators is not new.
    var onNewGames: (([GameDefinition]) -> Void)?
    private var scanGeneration = 0
    private var timeoutTask: Task<Void, Never>?

    var isScanning: Bool { scanState != nil }
    /// Revision of the rules providers use to decide what lists and how.
    /// Bump it when a provider change alters which media become entries
    /// or what an entry holds (2: MAME device and BIOS roms no longer
    /// list; 3: more PS3 light-gun games are marked;
    /// 4: so are NES, SNES and Genesis ones; 5: and Saturn and Dreamcast
    /// ones; 6: and Master System and Sega CD ones;
    /// 7: arcade and PlayStation games carry a player count;
    /// 8: and PlayStation ones a limit on it; 9: also in the built-in
    /// player, and saved data follows games to it; 10: the built-in player
    /// runs every console it can unless the user picked another emulator, and
    /// a file lists once; 11: disc games list from folders inside folders;
    /// 12: a copy on this Mac is preferred to one on a share;
    /// 13: Nintendo DS games list; 14: Cocoto Funfair on the PlayStation 2 is
    /// a light-gun game),
    /// so a library stored under the old rules rescans at launch.
    nonisolated static let scanRevision = 14
    /// Scan revision for entries whose rules are not known.
    nonisolated static let unknownScanRevision = 0

    /// False until some scan has been stored: launch then has nothing to
    /// paint and must scan.
    private(set) var hasStoredLibrary = false
    /// The scan revision the stored library was made under.
    private var storedScanRevision = GameLibrary.unknownScanRevision
    /// Whether launch must scan: nothing stored, or stored under older
    /// scan rules. Otherwise launch never walks the media directories;
    /// only an explicit rescan (or a config change) does.
    var needsLaunchScan: Bool { !hasStoredLibrary || storedScanRevision != currentScanRevision }
    /// Which emulator lists which console is a scan rule too: a library
    /// stored under other picks rescans at launch.
    private var currentScanRevision: Int { Self.scanRevision + consoleEmulators.fingerprint }

    init(
        providers: [EmulatorProvider],
        favorites: FavoriteStore,
        infoOverrides: GameInfoOverridesStore,
        fetchedMetadata: FetchedMetadataStore? = nil,
        manualMedia: ManualMediaStore? = nil,
        removedGames: RemovedGameStore? = nil,
        repository: LibraryRepository,
        fs: FileSystem & VolumeListing & FileDescribing,
        configuredConsoles: [ConsoleCatalog.Console] = [],
        consoleEmulators: ConsoleEmulatorSelection = .automatic,
        consoleNames: ConsoleNames = .standard,
        scanTimeout: TimeInterval = GameLibrary.defaultScanTimeout
    ) {
        self.providers = providers
        self.favorites = favorites
        self.infoOverrides = infoOverrides
        self.fetchedMetadata = fetchedMetadata
        self.manualMedia = manualMedia
        self.removedGames = removedGames
        self.repository = repository
        self.fs = fs
        self.configuredConsoles = configuredConsoles
        self.consoleEmulators = consoleEmulators
        self.consoleNames = consoleNames
        self.scanTimeout = scanTimeout
        // Load the stored game list so the UI paints instantly, without
        // touching any media directory.
        loadStoredEntries()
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
        // So do agent results arriving and the agent priority changing.
        fetchedMetadata?.addObserver { [weak self] in
            guard let self else { return }
            self.refreshEntries()
            self.notifyObservers()
        }
    }

    /// Layers the metadata: the emulator's own values, then agent results
    /// for what it left empty, then the Get Info overrides on top, and the
    /// console names of the user's region. Games
    /// the user retitled move to where their sort title places them; the
    /// base entries are already in title order.
    private func refreshEntries() {
        entries = GameTitleOrder.placingRetitled(baseEntries.map { game in
            let filled = fetchedMetadata.map { game.filling(from: $0.metadata(for: game.id)) } ?? game
            return filled.applying(infoOverrides.overrides(for: game.id)).named(by: consoleNames)
        })
        refreshShownEntries()
    }

    private func refreshShownEntries() {
        shownEntries = shownConsoles == nil ? entries : entries.filter { shows(consoleKey: $0.consoleKey) }
    }

    func shows(consoleKey: String) -> Bool { shownConsoles?.contains(consoleKey) ?? true }

    private func loadStoredEntries() {
        guard let stored = repository.load() else { return }
        hasStoredLibrary = true
        storedScanRevision = repository.storedScanRevision() ?? Self.unknownScanRevision
        let places = fs.mediaPlaces
        // A library stored under an older title order is put in order once.
        baseEntries = GameTitleOrder.sorted(
            Self.markAvailability(applyFavorites(LibraryScanMerger.listed(stored, places: places)), mountedRoots: places.mounted)
        )
        refreshEntries()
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

    // MARK: - Sources

    /// Swaps in other providers and picks. Games whose console moved to
    /// another emulator leave at once: launching one would still start the
    /// old emulator. `rescan` when the new sources may find other games; a
    /// scan the swap interrupts always starts over.
    func replaceSources(_ sources: LibrarySources, rescan: Bool = true) {
        let interrupted = isScanning
        cancelScan()
        retiredLaunchers = activeLaunchers
        providers = sources.providers
        configuredConsoles = sources.configuredConsoles
        consoleEmulators = sources.consoleEmulators
        guard rescan || interrupted else { return }
        baseEntries = baseEntries.filter(isListed)
        refreshEntries()
        scan()
    }

    /// Forgets the running scan; what its providers still report is ignored.
    func cancelScan() {
        timeoutTask?.cancel()
        timeoutTask = nil
        scanState = nil
        pendingRescan = nil
        overdue = nil
    }

    // MARK: - Scanning

    /// Rescans every provider.
    func scan() {
        scan(emulatorIDs: nil)
    }

    /// Rescans the providers in `emulatorIDs` (every provider when nil);
    /// the other providers' games are kept as they are. A request while a
    /// scan runs waits for it to end.
    func scan(emulatorIDs: Set<String>?) {
        guard scanState == nil else {
            pendingRescan = Self.union(pendingRescan, emulatorIDs)
            return
        }
        scanProviders = emulatorIDs.map { ids in providers.filter { ids.contains($0.id) } } ?? providers
        overdue = nil
        scanGeneration += 1
        let generation = scanGeneration
        scanState = LibraryScanState(generation: generation)
        notifyObservers()
        scheduleTimeout(generation: generation)
        loadProviders(generation: generation)
    }

    /// Rescans the emulators that find games for one console. What else
    /// those emulators run is refreshed along with it.
    func scan(consoleKey: String) {
        let ids = emulatorIDs(scanning: consoleKey)
        guard !ids.isEmpty else { return }
        scan(emulatorIDs: ids)
    }

    func canScan(consoleKey: String) -> Bool {
        !emulatorIDs(scanning: consoleKey).isEmpty
    }

    /// The set-up emulators for the console, and any that already list
    /// games for it (consoles only a playlist or software list names).
    private func emulatorIDs(scanning consoleKey: String) -> Set<String> {
        consoleEmulators.emulatorIDs(findingGamesFor: consoleKey)
            .union(baseEntries.filter { $0.consoleKey == consoleKey }.map(\.emulatorID))
            .intersection(providers.map(\.id))
    }

    /// Guards against a provider that never calls its completion: without a
    /// timeout `isScanning` would stay set and block every later scan.
    private func scheduleTimeout(generation: Int) {
        timeoutTask?.cancel()
        let timeout = scanTimeout
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled, let self, self.scanState?.generation == generation else { return }
            NSLog("GameLibrary scan timed out: nothing finished for \(Int(timeout)) seconds; keeping results of finished providers")
            self.finishScan()
        }
    }

    /// Loads every provider at the same time: they mostly wait for the
    /// disks and shares the games are on.
    private func loadProviders(generation: Int) {
        guard !scanProviders.isEmpty else {
            finishScan()
            return
        }
        for provider in scanProviders {
            let providerID = provider.id
            provider.loadGames { [weak self] games in
                self?.record(games, from: providerID, generation: generation)
            }
        }
    }

    private func record(_ games: [GameDefinition], from providerID: String, generation: Int) {
        guard scanState?.generation == generation else {
            recordLate(games, from: providerID, generation: generation)
            return
        }
        scanState?.record(providerID: providerID, games: markingManual(games.filter(isListed)))
        if scanState?.isComplete(providerIDs: scanProviders.map(\.id)) == true {
            finishScan()
        } else {
            // Time runs from the last sign of progress, so a big library
            // is not cut short.
            scheduleTimeout(generation: generation)
        }
    }

    /// Lists the games of a provider that took longer than the scan, which
    /// ended without it.
    private func recordLate(_ games: [GameDefinition], from providerID: String, generation: Int) {
        guard scanState == nil, let provider = overdue?.take(providerID, generation: generation) else { return }
        NSLog("GameLibrary: %@ finished after the scan had ended", providerID)
        scanProviders = [provider]
        var state = LibraryScanState(generation: generation)
        state.record(providerID: providerID, games: markingManual(games.filter(isListed)))
        scanState = state
        finishScan()
    }

    /// Ends the running scan, whether every provider finished or the
    /// deadline passed: merges what the finished providers produced over
    /// the previous library, publishes and persists it. Entries of
    /// providers that did not finish are kept from the previous library,
    /// so a stuck provider never wipes its games.
    private func finishScan() {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let state = scanState else { return }
        scanState = nil

        let unfinished = Set(providers.map(\.id)).subtracting(state.finishedProviderIDs)
        if overdue == nil {
            overdue = OverdueProviders(
                generation: state.generation,
                loading: scanProviders.filter { unfinished.contains($0.id) },
                isWholeLibrary: scanProviders.count == providers.count
            )
        }
        let merged = LibraryScanMerger.merge(
            // Asked now: the user may have removed games during the scan.
            fresh: state.accumulated(providerIDs: scanProviders.map(\.id)).filter { removedGames?.holds($0) != true },
            previous: baseEntries.filter(isListed),
            unfinishedEmulatorIDs: unfinished,
            places: fs.mediaPlaces,
            favoriteIDs: favorites.names,
            runner: consoleEmulators.emulatorID(for:)
        )
        if merged.droppedDuplicates > 0 {
            NSLog("GameLibrary dropped %d duplicate entries", merged.droppedDuplicates)
        }
        let knownIDs = Set(baseEntries.map(\.id))
        baseEntries = merged.entries
        // Persist base entries only; info overrides are re-applied on
        // load, so editing them never mutates the repository.
        // Entries kept from providers this scan did not refresh are still
        // as old as before; only a scan that refreshed every provider (or
        // the first one, which keeps nothing) is wholly current.
        if unfinished.isEmpty || overdue?.isSettled == true || !hasStoredLibrary {
            storedScanRevision = currentScanRevision
        }
        repository.replaceAll(with: baseEntries, scanRevision: storedScanRevision)
        hasStoredLibrary = true
        let moves = GameDataMoves.into(baseEntries) + merged.moves
        dataCarriers.forEach { $0.carry(moves) }
        refreshEntries()
        notifyObservers()
        let movedIDs = Set(moves.filter { knownIDs.contains($0.from.id) }.map(\.to.id))
        let newGames = entries.filter { !knownIDs.contains($0.id) && !movedIDs.contains($0.id) }
        if !newGames.isEmpty { onNewGames?(newGames) }
        if let pending = pendingRescan {
            pendingRescan = nil
            scan(emulatorIDs: pending.isEmpty ? nil : pending)
        }
    }

    /// Merges two rescan requests; nil (everything) wins.
    private nonisolated static func union(_ pending: Set<String>?, _ request: Set<String>?) -> Set<String> {
        guard let request, pending != [] else { return [] }
        return (pending ?? []).union(request)
    }

    private func isListed(_ game: GameDefinition) -> Bool {
        consoleEmulators.lists(consoleKey: game.consoleKey, emulatorID: game.emulatorID)
    }

    // MARK: - Dragged-in media

    /// Marks the provider results the user dragged in.
    private func markingManual(_ games: [GameDefinition]) -> [GameDefinition] {
        guard let manualMedia else { return games }
        return games.map { game in
            guard manualMedia.contains(path: game.mediaURL.standardizedFileURL.path, emulatorID: game.emulatorID) else { return game }
            var copy = game
            copy.isManual = true
            return copy
        }
    }

    /// The configured emulators that can run the file at `url`.
    func emulators(accepting url: URL) -> [ManualImportPlan.Emulator] {
        guard manualMedia != nil else { return [] }
        return providers.compactMap { provider in
            guard let action = consoleEmulators.importAction(for: url, isDirectory: false, emulatorID: provider.id) else {
                return nil
            }
            // Installing needs a provider that can; listing needs none.
            if action == .install, !(provider is PackageInstallingProvider) { return nil }
            return ManualImportPlan.Emulator(id: provider.id, displayName: provider.displayName, action: action)
        }
    }

    /// One package's install result.
    struct PackageInstallReport: Sendable {
        let package: URL
        let result: Result<PackageInstallOutcome, PackageInstallError>
    }

    /// Installs dragged-in packages with the emulator's own installer, one
    /// after another off the main actor, then rescans that emulator so an
    /// installed game lists. The packages themselves are never listed.
    func installPackages(
        _ urls: [URL],
        emulatorID: String,
        completion: @escaping @MainActor ([PackageInstallReport]) -> Void
    ) {
        guard let installer = (providers.first { $0.id == emulatorID } as? PackageInstallingProvider)?.packageInstaller else {
            completion(urls.map { PackageInstallReport(package: $0, result: .failure(.launchFailed("no installer for \(emulatorID)"))) })
            return
        }
        BackgroundDiskWork.run({
            urls.map { url in
                PackageInstallReport(package: url, result: Result { () throws(PackageInstallError) in try installer.install(url) })
            }
        }, then: { [weak self] reports in
            if reports.contains(where: { if case .success = $0.result { true } else { false } }) {
                self?.scan(emulatorIDs: [emulatorID])
            }
            completion(reports)
        })
    }

    /// Adds dragged-in media for one emulator and rescans that emulator,
    /// so the files list as games of their own.
    func addManualMedia(_ urls: [URL], emulatorID: String) {
        guard let manualMedia, !urls.isEmpty else { return }
        removedGames?.forget(urls.map(\.standardizedFileURL))
        manualMedia.add(urls.map { ManualMedia(path: $0.standardizedFileURL.path, emulatorID: emulatorID) })
        scan(emulatorIDs: [emulatorID])
    }

    // MARK: - Removing games

    var hasRemovedGames: Bool { removedGames?.isEmpty == false }

    /// Takes a game out of the library at once. While its files are there it
    /// stays out of later scans, until it is restored or added again.
    func remove(_ game: GameDefinition, filesAreGone: Bool) {
        if filesAreGone {
            if game.isManual {
                manualMedia?.remove(ManualMedia(path: game.defaultMediaURL.path, emulatorID: game.emulatorID))
            }
        } else {
            removedGames?.add(game)
        }
        baseEntries.removeAll { $0.id == game.id }
        repository.replaceAll(with: baseEntries, scanRevision: storedScanRevision)
        refreshEntries()
        notifyObservers()
        // The running scan may have seen the files before they went.
        if filesAreGone, isScanning { scan() }
    }

    /// Lists every removed game again whose files are still there.
    func restoreRemovedGames() {
        guard hasRemovedGames else { return }
        removedGames?.forgetAll()
        scan()
    }

    /// Lets files the user adds list even if they were removed before.
    func welcomeBack(_ files: [URL]) {
        removedGames?.forget(files)
    }

    /// Drops entries whose id was already seen, keeping the first
    /// occurrence (see `LibraryScanMerger.deduped`).
    nonisolated static func deduped(_ games: [GameDefinition], places: MediaPlaces = MediaPlaces()) -> [GameDefinition] {
        LibraryScanMerger.deduped(games, places: places)
    }

    private func applyFavorites(_ games: [GameDefinition]) -> [GameDefinition] {
        LibraryScanMerger.applyingFavorites(games, favoriteIDs: favorites.names)
    }

    /// Marks games whose media sits on an unmounted volume as unavailable.
    nonisolated static func markAvailability(
        _ games: [GameDefinition],
        mountedRoots: Set<String>
    ) -> [GameDefinition] {
        LibraryScanMerger.markAvailability(games, mountedRoots: mountedRoots)
    }

    func launcher(for emulatorID: String) -> GameLauncher? {
        providers.first { $0.id == emulatorID }?.launcher
    }

    /// Launchers with a game process currently running, across every backend
    /// and launch path (library window or cabinet mode). Used at quit to stop
    /// emulators this app started.
    var activeLaunchers: [GameLauncher] {
        (providers.map(\.launcher) + retiredLaunchers).filter(\.isRunning)
    }

    // MARK: - Filtering

    var counts: Counts {
        LibraryFilter.counts(for: shownEntries)
    }

    /// Pure aggregate so the sidebar counts can be tested without a library
    /// scan or UI.
    nonisolated static func counts(for entries: [GameDefinition]) -> Counts {
        LibraryFilter.counts(for: entries)
    }

    /// The filter facet stacks (console, genre, controller, players,
    /// decade), with per-option counts over the playable entries.
    var filterFacets: [FilterFacet] {
        LibraryFilter.facets(
            for: shownEntries, configuredConsoles: configuredConsoles.filter { shows(consoleKey: $0.key) }
        )
    }

    /// Every console, shown or not, with how many games it has.
    var everyConsole: [FilterFacet.Option] {
        LibraryFilter.consoleOptions(for: entries.filter { !$0.isBios }, configuredConsoles: configuredConsoles)
    }

    nonisolated static func facets(
        for entries: [GameDefinition],
        configuredConsoles: [ConsoleCatalog.Console] = []
    ) -> [FilterFacet] {
        LibraryFilter.facets(for: entries, configuredConsoles: configuredConsoles)
    }

    /// Applies a `FilterState` from either library screen.
    func filtered(_ filter: FilterState) -> [GameDefinition] {
        LibraryFilter.filtered(entries: shownEntries, filter: filter)
    }

    /// The same over every console's games, shown or not.
    func filteredFromEveryConsole(_ filter: FilterState) -> [GameDefinition] {
        LibraryFilter.filtered(entries: entries, filter: filter)
    }

    nonisolated static func filtered(entries: [GameDefinition], filter: FilterState) -> [GameDefinition] {
        LibraryFilter.filtered(entries: entries, filter: filter)
    }
}
