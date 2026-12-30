import Foundation

/// Folds scanned files into one listing per game. The discs of a
/// multi-disc set list once, as the first disc (the emulator swaps discs
/// mid-game), and copies of one game (other regions, re-dumps, MAME
/// clones) list once too. Every file stays reachable as one of the
/// listing's `media`, which Get Info chooses between.
///
/// Pure and idempotent: grouping an already grouped list changes nothing,
/// so stored libraries and fresh scans go through the same rules. Media the
/// user dragged in (`isManual`) is never grouped: it lists as dropped.
enum GameGrouping {
    static func grouped(_ games: [GameDefinition], places: MediaPlaces = MediaPlaces()) -> [GameDefinition] {
        var members: [String: [GameDefinition]] = [:]
        var order: [String] = []
        for game in games {
            let key = groupKey(for: game)
            if members[key] == nil {
                order.append(key)
            }
            members[key, default: []].append(game)
        }
        return order.compactMap { members[$0].flatMap { listing($0, places: places) } }
    }

    /// Games sharing this key are one game. Never crosses backends or
    /// consoles: the arcade and PlayStation "Time Crisis" are different
    /// games. MAME, also the built-in one, knows its clone families; disc and cartridge
    /// backends go by title, with region, language, version and disc tags
    /// dropped.
    static func groupKey(for game: GameDefinition) -> String {
        if game.isManual {
            return "manual|" + game.id
        }
        let scope = "\(game.emulatorID)|\(game.consoleKey)|"
        if usesCloneFamilies(game) {
            return scope + "set:" + (game.cloneOf ?? game.setName)
        }
        let title = normalizedTitle(game.title)
        return scope + (title.isEmpty ? "id:" + game.id : "title:" + title)
    }

    /// "Operative, The - No One Lives Forever (Europe) (En,Fr)" and
    /// "The Operative - No One Lives Forever (EU)" both become
    /// "operative no one lives forever".
    static func normalizedTitle(_ title: String) -> String {
        DiscNaming.removingDiscTag(title)
            .lowercased()
            .replacingOccurrences(of: #"[\(\[][^\)\]]*[\)\]]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #",\s*the\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*the\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func usesCloneFamilies(_ game: GameDefinition) -> Bool {
        EmulatorBackend.listsSets(emulatorID: game.emulatorID, consoleKey: game.consoleKey)
    }

    /// The one listing for a group: the leading member's identity, every
    /// member's files as choices. It boots the leading member's own file, or
    /// the same version of the game where that is easier to read.
    private static func listing(_ members: [GameDefinition], places: MediaPlaces) -> GameDefinition? {
        guard let lead = members.min(by: leads) else { return nil }
        var seen: Set<String> = []
        let media = members
            .flatMap(\.mediaChoices)
            .filter { seen.insert($0.url.path).inserted }
            .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        // A dragged-in disc keeps its marker: the user chose that disc.
        let keepsTitle = usesCloneFamilies(lead) || lead.isManual
        let title = keepsTitle ? lead.title : DiscNaming.removingDiscTag(lead.title)
        guard !lead.isManual, let nearer = nearer(than: lead, in: media, places: places) else { return lead.grouping(media, title: title) }
        var listing = lead.booting(nearer).grouping(media, title: title)
        listing.available = true
        return listing
    }

    /// The same version as `lead`, or for a set the same set, in a
    /// place that is easier to read; nil when it is best where it is.
    private static func nearer(than lead: GameDefinition, in media: [GameMedia], places: MediaPlaces) -> GameMedia? {
        func stem(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent.lowercased() }
        let own = lead.ownMedia, version = GameVersion(file: own.url)
        let isSet = usesCloneFamilies(lead)
        let same = media.filter { choice in
            guard places.reach(of: choice.url) < places.reach(of: own.url) else { return false }
            return isSet
                ? choice.launchName == own.launchName
                : GameVersion(file: choice.url) == version
        }
        // One of the same name shares its saves, too.
        return same.min { a, b in
            let reaches = (places.reach(of: a.url), places.reach(of: b.url))
            if reaches.0 != reaches.1 { return reaches.0 < reaches.1 }
            return stem(a.url) == stem(own.url) && stem(b.url) != stem(own.url)
        }
    }

    /// The default member: a parent set before its clones, the first disc
    /// before later ones, then by path so the choice (and so the
    /// listing's id) is stable across scans.
    private static func leads(_ a: GameDefinition, _ b: GameDefinition) -> Bool {
        let aClone = a.cloneOf != nil
        let bClone = b.cloneOf != nil
        if aClone != bClone {
            return !aClone
        }
        let aDisc = usesCloneFamilies(a) ? 1 : (a.ownMedia.disc ?? 1)
        let bDisc = usesCloneFamilies(b) ? 1 : (b.ownMedia.disc ?? 1)
        if aDisc != bDisc {
            return aDisc < bDisc
        }
        return a.mediaURL.path.localizedStandardCompare(b.mediaURL.path) == .orderedAscending
    }
}

extension GameDefinition {
    /// The discs that can be put in while the game runs, by number: those of
    /// the same region, and of the same edition where there are several. Empty
    /// for a game on one disc.
    /// - Parameter file: what is started.
    func discs(startingFrom file: URL) -> [Int: URL] {
        func edition(_ name: URL) -> String { DiscNaming.removingDiscTag(name.deletingPathExtension().lastPathComponent) }
        func region(_ name: URL) -> String? { DiscNaming.region(in: edition(name)) }
        guard let first = DiscNaming.discNumber(in: file.lastPathComponent) else { return [:] }
        let others = mediaChoices.filter { $0.disc != nil && $0.disc != first && region($0.url) == region(file) }
        var discs = Dictionary(grouping: others) { $0.disc ?? 0 }.compactMapValues { copies in
            (copies.first { edition($0.url) == edition(file) } ?? copies.first)?.url
        }
        guard !discs.isEmpty else { return [:] }
        discs[first] = file
        return discs
    }

    /// What all discs of the game go by, fit for a file name; nil for a game
    /// on one disc.
    var discSetName: String? {
        guard Set(mediaChoices.compactMap(\.disc)).count > 1 else { return nil }
        let name = GameGrouping.normalizedTitle(title)
        return name.isEmpty ? nil : name
    }
}
