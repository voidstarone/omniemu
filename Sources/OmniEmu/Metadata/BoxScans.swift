import Foundation

/// The scans of one release's box, by file name.
struct BoxScanFiles: Codable, Equatable, Sendable {
    /// LaunchBox's name of the market; empty when it gives none.
    var region: String
    var front: String?
    var back: String?
    var spine: String?
}

/// Knows which scans there are of a game's boxes.
protocol BoxScanLookup: Sendable {
    /// Every release's scans of the first of `titles` known on the console.
    func boxScans(consoleKey: String, titles: [String]) async -> AgentLookup<[BoxScanFiles]>
}

/// The scans themselves. Either may be missing.
struct BoxScans: Equatable, Sendable {
    var back: Data?
    var spine: Data?

    /// The back without a spine beside it. That one stands in for a missing
    /// spine if `fillsSpine`.
    func separated(by layout: BoxBackLayout, fillsSpine: Bool) -> BoxScans {
        guard let scan = back.flatMap({ BoxBackScan(separating: $0, layout: layout) }) else { return self }
        return BoxScans(back: scan.back, spine: spine ?? (fillsSpine ? scan.spine : nil))
    }
}

/// Finds the back and the spine of a game's box.
@MainActor
protocol BoxScanFinding: AnyObject {
    /// Nil when no source has any, or none could be reached.
    /// - Parameter backLayout: takes the spine off a back that shows it too;
    ///   nil leaves the back as it is.
    func boxScans(for game: GameDefinition, backLayout: BoxBackLayout?) async -> BoxScans?
}

/// Picks the release whose box goes with the game's own cover.
enum BoxScanChoice {
    private static let northAmerica = ["North America", "United States", "Canada", "World"]
    private static let europe = [
        "Europe", "United Kingdom", "World", "Australia", "Oceania", "Germany", "France", "Spain", "Italy", "The Netherlands",
    ]
    private static let japan = ["Japan", "Asia", "World"]

    /// The back and spine to go with the game's cover: both from one release
    /// if any has both, else from releases of one market. Nothing from another
    /// market, where the console may have had another name.
    static func best(of scans: [BoxScanFiles], for query: AgentQuery) -> BoxScanFiles? {
        let home = market(of: query) ?? coverMarket(of: scans)
        // Scans of unnamed markets last.
        let order = home + [""]
        let candidates = scans.filter { order.contains($0.region) && ($0.back != nil || $0.spine != nil) }
        let sorted = inOrder(candidates, by: order, region: \.region)
        if let whole = sorted.first(where: { $0.back != nil && $0.spine != nil }) { return whole }
        guard let first = sorted.first else { return nil }
        return BoxScanFiles(
            region: first.region, back: sorted.lazy.compactMap(\.back).first, spine: sorted.lazy.compactMap(\.spine).first
        )
    }

    /// Where the cover is from when the game does not say: the first market
    /// with a front, as `inOrder` picks it.
    private static func coverMarket(of scans: [BoxScanFiles]) -> [String] {
        let markets = [northAmerica, europe, japan]
        let regions = { (scans: [BoxScanFiles]) in Set(scans.map(\.region)) }
        let fronts = regions(scans.filter { $0.front != nil })
        return markets.first { !fronts.isDisjoint(with: $0) }
            ?? markets.first { !regions(scans).isDisjoint(with: $0) }
            ?? northAmerica
    }

    /// `items` with the game's own market first. Items of one region keep
    /// their order.
    static func inOrder<Item>(_ items: [Item], for query: AgentQuery, region: (Item) -> String) -> [Item] {
        inOrder(items, by: (market(of: query) ?? []) + northAmerica + europe + japan, region: region)
    }

    private static func inOrder<Item>(_ items: [Item], by order: [String], region: (Item) -> String) -> [Item] {
        items.enumerated()
            .map { (rank: order.firstIndex(of: region($0.element)) ?? order.count, offset: $0.offset, item: $0.element) }
            .sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }
            .map(\.item)
    }

    /// From the disc's serial, else from the region tag dumps carry.
    private static func market(of query: AgentQuery) -> [String]? {
        if let serial = query.serial?.uppercased(), let market = market(ofSerial: serial, consoleKey: query.game.consoleKey) {
            return market
        }
        // What the game is matched to found its cover, so that goes first.
        let names = query.titles + [query.game.title, query.game.setName, query.game.mediaURL.lastPathComponent]
        let tags: [(String, [String])] = [("(USA", northAmerica), ("(Europe", europe), ("(Japan", japan)]
        return names.lazy.compactMap { name in tags.first { tag, _ in name.contains(tag) }?.1 }.first
    }

    private static func market(ofSerial serial: String, consoleKey: String) -> [String]? {
        if [DolphinProvider.gameCube.key, DolphinProvider.wii.key].contains(consoleKey) {
            switch serial.dropFirst(3).first {
            case "E": return northAmerica
            case "J": return japan
            case nil: return nil
            default: return europe
            }
        }
        // Sony's: SLUS and BLUS, SLES and BCES, SLPM and BLJM.
        guard ["psx", "ps2", "ps3", "psp"].contains(consoleKey) else { return nil }
        switch serial.dropFirst(2).first {
        case "U": return northAmerica
        case "E": return europe
        case "P", "J": return japan
        default: return nil
        }
    }
}

/// Downloads LaunchBox's scans and keeps them on disk, no larger than they
/// are shown.
struct BoxScanStore: Sendable {
    let directory: URL
    let http: HTTPClient
    let fs: FileSystem

    func image(named name: String) async -> Data? {
        guard let url = LaunchBoxImages.url(named: name) else { return nil }
        let file = directory.appendingPathComponent(name)
        if let kept = try? fs.readData(from: file), ImageFormat.detect(kept) != nil { return kept }
        guard case .ok(let data) = await http.get(url), ImageFormat.detect(data) != nil else { return nil }
        let image = ImageShrinker.shrunk(data)
        do {
            try fs.createDirectory(at: directory, withIntermediateDirectories: true)
            try fs.writeData(image, to: file, options: .atomic)
        } catch {
            NSLog("Box scans: cannot keep %@: %@", name, error.localizedDescription)
        }
        return image
    }
}

/// Looks a game's scans up and fetches the best ones.
struct BoxScanFinder: Sendable {
    let lookup: BoxScanLookup
    let store: BoxScanStore
    /// False for games the user keeps the source away from.
    let covers: @Sendable (GameDefinition) -> Bool

    func scans(for query: AgentQuery) async -> BoxScans? {
        guard covers(query.game),
              case .found(let releases) = await lookup.boxScans(consoleKey: query.game.consoleKey, titles: query.titles),
              let files = BoxScanChoice.best(of: releases, for: query) else { return nil }
        async let back = image(files.back)
        async let spine = image(files.spine)
        let scans = await BoxScans(back: back, spine: spine)
        return scans == BoxScans() ? nil : scans
    }

    private func image(_ name: String?) async -> Data? {
        guard let name else { return nil }
        return await store.image(named: name)
    }
}
