import Foundation

/// Precomputed sidebar counts. `playable` excludes BIOS rom sets, matching
/// the general game lists; favorites and light guns count every entry.
struct LibraryCounts: Equatable, Sendable {
    let playable: Int
    let favorites: Int
    let lightGuns: Int
}

/// Pure filtering and facet rules over a list of games, independent of how
/// the library is scanned or stored.
enum LibraryFilter {
    static func counts(for entries: [GameDefinition]) -> LibraryCounts {
        var playable = 0
        var favorites = 0
        var lightGuns = 0
        for entry in entries {
            if !entry.isBios { playable += 1 }
            if entry.isFavorite { favorites += 1 }
            if entry.isLightGun { lightGuns += 1 }
        }
        return LibraryCounts(playable: playable, favorites: favorites, lightGuns: lightGuns)
    }

    /// The filter facet stacks (console, genre, controller, players,
    /// decade), with per-option counts over the playable entries. BIOS sets are not
    /// counted or offered. Consoles list oldest first; configured ones
    /// appear with a zero count when no games scan for them yet.
    static func facets(
        for entries: [GameDefinition],
        configuredConsoles: [ConsoleCatalog.Console] = []
    ) -> [FilterFacet] {
        let playable = entries.filter { !$0.isBios }

        let consoleOptions = consoleOptions(for: playable, configuredConsoles: configuredConsoles)

        var genreCounts: [String: Int] = [:]
        for entry in playable { genreCounts[entry.genreBucket, default: 0] += 1 }
        let genreOptions = genreCounts.map { FilterFacet.Option(id: $0.key, title: GameGenre.title(ofBucket: $0.key), count: $0.value) }
            .sorted { $0.count == $1.count ? $0.title < $1.title : $0.count > $1.count }

        var controllerCounts: [ControllerKind: Int] = [:]
        for entry in playable {
            for kind in entry.controllerKinds { controllerCounts[kind, default: 0] += 1 }
        }
        // Declaration order keeps the cabinet selector buckets first;
        // options without games are dropped by the renderers.
        let controllerOptions = ControllerKind.allCases.compactMap { kind in
            controllerCounts[kind].map { FilterFacet.Option(id: kind.rawValue, title: kind.label, count: $0) }
        }

        var playerCounts: [PlayerCount: Int] = [:]
        for entry in playable { playerCounts[entry.playerCount, default: 0] += 1 }
        let playerOptions = PlayerCount.allCases.compactMap { choice in
            playerCounts[choice].map { FilterFacet.Option(id: choice.rawValue, title: choice.label, count: $0) }
        }

        var decadeCounts: [String: Int] = [:]
        for entry in playable {
            if let decade = entry.decade { decadeCounts[decade, default: 0] += 1 }
        }
        let decadeOptions = decadeCounts.map { FilterFacet.Option(id: $0.key, title: $0.key, count: $0.value) }
            .sorted { $0.id < $1.id }

        return [
            FilterFacet(name: .console, title: FilterFacet.Name.console.title, options: consoleOptions),
            FilterFacet(name: .genre, title: FilterFacet.Name.genre.title, options: genreOptions),
            FilterFacet(name: .controller, title: FilterFacet.Name.controller.title, options: controllerOptions),
            FilterFacet(name: .players, title: FilterFacet.Name.players.title, options: playerOptions),
            FilterFacet(name: .decade, title: FilterFacet.Name.decade.title, options: decadeOptions),
        ]
    }

    /// The console facet's options for games that are no BIOS sets.
    static func consoleOptions(
        for playable: [GameDefinition], configuredConsoles: [ConsoleCatalog.Console]
    ) -> [FilterFacet.Option] {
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
        // Consoles that are set up but have no scanned games yet still list.
        for console in configuredConsoles where consoleCounts[console.key] == nil {
            consoleTitles[console.key] = console.title
            consoleOrder.append(console.key)
        }
        return ConsoleCatalog.oldestFirst(consoleOrder, key: { $0 }).map { key in
            FilterFacet.Option(id: key, title: consoleTitles[key] ?? key, count: consoleCounts[key] ?? 0)
        }
    }

    /// Applies sidebar/cabinet filters. BIOS roms stay hidden unless the
    /// state pins a specific system (the old BIOSes row path). Facet options
    /// OR within a facet and AND across facets.
    static func filtered(entries: [GameDefinition], filter: FilterState) -> [GameDefinition] {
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
        if !filter.playerCounts.isEmpty {
            result = result.filter { filter.playerCounts.contains($0.playerCount) }
        }
        if !filter.decades.isEmpty {
            result = result.filter { $0.decade.map(filter.decades.contains) ?? false }
        }
        // Platform words in the search ("ps2", "mame") come from the whole
        // library, not the already-narrowed result, so they keep meaning
        // a platform whatever else is filtered.
        let query = LibrarySearchQuery(filter.search, platformsIn: entries)
        if !query.isEmpty {
            result = result.filter(query.matches)
        }
        return result
    }
}
