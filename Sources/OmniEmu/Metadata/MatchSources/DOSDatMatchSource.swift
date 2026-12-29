import Foundation

/// Searches the DOS catalogs (libretro's dat and the Total DOS
/// Collection) for a game the scan did not identify, or identified
/// wrongly. The games the game's own files point at come first, best
/// first, even when too weak to apply at scan time; then every catalog
/// title the typed text finds. The file candidate the evidence singles
/// out (`DOSGameMatch.evident`) is offered on `.gameFiles` evidence, which
/// auto-matching trusts whatever the archive is called; the rest are
/// offered on their titles. A match is the catalog's name (libretro's
/// where it has one, which is also the libretro-thumbnails image name),
/// so the artwork is pinned to that agent; the title-keyed info sources
/// (IGDB, LaunchBox) read the same name.
struct DOSDatMatchSource: MatchSearchSource {
    let displayName = String(localized: "DOS game catalogs")
    let catalogs: DOSGameCatalogProviding
    let evidenceReader: DOSGameEvidenceReading
    /// The artwork agent a chosen name pins the game to.
    let artworkAgentID: String

    /// File-based candidates offered ahead of the title search.
    static let fileCandidateLimit = 5

    func supports(_ game: GameDefinition) -> Bool {
        game.consoleKey == DOSGameScannerImpl.console.key
    }

    func search(_ text: String, for game: GameDefinition) async -> MatchSearchOutcome {
        let catalog = await catalogs.catalog()
        guard !catalog.isEmpty else {
            return .failed(String(localized: "The DOS game catalogs could not be downloaded."))
        }
        let suggested = await fileCandidates(for: game, catalog: catalog)
        let found = TitleSearch.rank(Self.titles(in: catalog), query: text, titles: { $0.titles })
        var seen = Set(suggested.map(\.title))
        let searched = found.filter { seen.insert($0.title).inserted }
        return .found((suggested + searched).map { entry in
            MatchCandidate(
                title: entry.title,
                detail: entry.detail,
                sourceName: displayName,
                matchName: entry.title,
                agentID: artworkAgentID,
                evidence: entry.evidence
            )
        })
    }

    /// What the game's files and name point at, read off the main actor.
    private func fileCandidates(for game: GameDefinition, catalog: DOSGameCatalog) async -> [TitleEntry] {
        let reader = evidenceReader
        let media = game.mediaURL
        let name = media.deletingPathExtension().lastPathComponent
        return await Task.detached(priority: .userInitiated) {
            guard let evidence = reader.evidence(for: media, name: name) else { return [] }
            let match = DOSGameMatcher.match(evidence, catalog: catalog)
            let evident = match.evident
            return match.candidates
                .prefix(Self.fileCandidateLimit)
                .map { identity in
                    let facts = [identity.year, identity.publisher].compactMap { $0 }.joined(separator: " · ")
                    let detail = [String(localized: "Matches this game's files"), facts.isEmpty ? nil : facts].compactMap { $0 }.joined(separator: " · ")
                    return TitleEntry(
                        title: identity.title,
                        titles: [identity.title],
                        detail: detail,
                        evidence: identity == evident ? .gameFiles : .title
                    )
                }
        }.value
    }

    /// One entry per game: the catalogs list a game once per release.
    struct TitleEntry: Equatable, Sendable {
        let title: String
        /// Every spelling the catalogs give it, each searched.
        let titles: [String]
        /// "1993 · id Software" (every year known, earliest first).
        let detail: String
        var evidence: MatchEvidence = .title
    }

    static func titles(in catalog: DOSGameCatalog) -> [TitleEntry] {
        catalog.families.filter { !$0.key.isEmpty }.map { family in
            let years = Set(family.releases.compactMap(\.year)).sorted().joined(separator: ", ")
            let publisher = family.releases.lazy.compactMap(\.publisher).first
            let detail = [years.isEmpty ? nil : years, publisher].compactMap { $0 }.joined(separator: " · ")
            var spellings = [family.title]
            for release in family.releases where !spellings.contains(release.title) {
                spellings.append(release.title)
            }
            return TitleEntry(title: family.title, titles: spellings, detail: detail)
        }
    }
}
