import Foundation

/// What is known of one DOS game on disk: its name and its files.
struct DOSGameEvidence: Equatable, Sendable {
    struct File: Equatable, Sendable {
        /// Upper-cased base name.
        let name: String
        let size: UInt64
        /// From a zip's directory, or hashed for a folder's programs; nil
        /// when not read.
        let crc32: UInt32?
        /// Folders between the archive (or game folder) root and the file.
        let depth: Int
        /// A setup, extender or driver program (`DOSProgramPicker.isHelper`).
        let isHelper: Bool

        init(name: String, size: UInt64, crc32: UInt32?, depth: Int, isHelper: Bool = false) {
            self.name = name.uppercased()
            self.size = size
            self.crc32 = crc32
            self.depth = depth
            self.isHelper = isHelper
        }
    }

    /// The archive's or folder's name without extension ("DOSBOX_WAR2").
    let name: String
    let files: [File]
}

/// A catalog game a DOS game was matched to.
struct DOSGameIdentity: Codable, Equatable, Sendable {
    var title: String
    var year: String?
    var publisher: String?
    var genre: String?
    /// The evidence behind it, in the matcher's units (see `DOSGameMatcher`).
    var score: Double
}

struct DOSGameMatch: Equatable, Sendable {
    /// The game, when the evidence is strong and unrivalled.
    var identified: DOSGameIdentity?
    /// Best first, one per game: what Find Match offers.
    var candidates: [DOSGameIdentity]

    static let none = DOSGameMatch(identified: nil, candidates: [])

    /// The one game the evidence points at: the identified game, else the
    /// best candidate when no other reaches 1/`DOSGameMatcher.rivalRatio`
    /// of its score, however weak it is ("indyjones.zip": one program
    /// only Fate of Atlantis has). Nil when candidates tie ("Shadow":
    /// Shadow Warrior and Shadoworlds share as much), so a name the scan
    /// would not apply is still never a guess among equals.
    var evident: DOSGameIdentity? {
        if let identified { return identified }
        guard let best = candidates.first, best.score > 0 else { return nil }
        guard candidates.count > 1 else { return best }
        return candidates[1].score > best.score / DOSGameMatcher.rivalRatio ? nil : best
    }
}

/// Names a DOS game from several signals, each weighted by how rare it is
/// across the catalog (inverse document frequency over title families:
/// ln(N / families with the signal), about 10 for a signal only one game
/// has):
///
/// - Collection files: each file whose name and size a Total DOS
///   Collection release keeps adds its rarity to that release's game. The
///   total is scaled by how well the best release fits (weighted Jaccard
///   of archive and release), so an add-on or bundle that merely contains
///   the game ranks below the game.
/// - libretro exact keys: a file whose name, size and CRC libretro's dat
///   lists adds 1.7 x its rarity (half for a helper program): one unique
///   match identifies on its own, as before.
/// - Names: a program (or large data file) named like one of a game's
///   that did not match by size (another version: WAR2.EXE, TNFS.EXE)
///   adds 0.8 x the name's rarity.
/// - The archive's name: the same as a title's run-together form adds 10
///   (16 when no file is known at all and the name has six letters or
///   more: then nothing contradicts it); the same after dropping a
///   version and "demo"/"dos"/"s" adds 8; an abbreviation of a scored
///   game's title ("needfspd", "war2") adds 5. A year in the name that
///   one of the game's releases has adds 3.
///
/// Games whose titles extend one another ("Carmageddon", "Carmageddon:
/// Splat Pack") are clustered and never rivals. The best cluster
/// identifies when it scores `threshold` or more and no other cluster
/// reaches 1/`rivalRatio` of it; when several do, the one the archive's
/// name supports wins, if exactly one is. Within the cluster the shortest
/// title scoring `baseTitleShare` of the best is named: the base game,
/// not an add-on that shares its files.
enum DOSGameMatcher {
    /// Bump when the rules change, so cached identifications are redone.
    static let version = 1
    static let threshold = 12.0
    static let rivalRatio = 1.5
    static let baseTitleShare = 0.8

    static let exactKeyWeight = 1.7
    static let helperFactor = 0.5
    static let nameWeight = 0.8
    static let maxNameFamilies = 30
    static let exactTitleWeight = 10.0
    static let uncontestedTitleWeight = 16.0
    static let uncontestedTitleLength = 6
    static let stemTitleWeight = 8.0
    static let abbreviationWeight = 5.0
    static let yearWeight = 3.0
    /// Known evidence below this leaves an archive name uncontested.
    static let contestedEvidence = 5.0
    /// Names this deep or shallower count for the name signal: the
    /// game's own programs, not tools buried in subfolders.
    static let maxNamedDepth = 2
    /// Candidates kept for Find Match.
    static let candidateLimit = 10
    private static let clusteredCandidates = 20

    static func match(_ evidence: DOSGameEvidence, catalog: DOSGameCatalog) -> DOSGameMatch {
        guard !catalog.isEmpty else { return .none }
        var tally = Tally(catalog: catalog)
        tally.addCollectionFiles(evidence.files)
        tally.addLibretroFiles(evidence.files)
        tally.addNames(evidence.files)
        tally.addArchiveName(evidence.name)
        return tally.decision()
    }

    /// Scores per title family for one game.
    private struct Tally {
        let catalog: DOSGameCatalog
        var scores: [Int: Double] = [:]
        var matchedNames: [Int: Set<String>] = [:]
        /// Collection release -> matched weight.
        var releaseWeights: [Int: Double] = [:]
        var fits: [Int: (fit: Double, release: Int)] = [:]
        /// Family -> libretro games matched exactly.
        var libretroGames: [Int: [Int]] = [:]
        /// Families the archive's name supports.
        var named: Set<Int> = []
        /// Weight of every file either catalog recognized.
        var known = 0.0

        init(catalog: DOSGameCatalog) {
            self.catalog = catalog
        }

        func rarity(_ families: Int) -> Double {
            log(Double(catalog.familyCount) / Double(max(families, 1)))
        }

        mutating func credit(_ families: some Sequence<Int>, _ weight: Double, name: String? = nil) {
            for family in families {
                scores[family, default: 0] += weight
                if let name { matchedNames[family, default: []].insert(name) }
            }
        }

        mutating func addCollectionFiles(_ files: [DOSGameEvidence.File]) {
            guard let index = catalog.fingerprints else { return }
            var seen: Set<UInt64> = []
            for file in files where file.size >= DOSFingerprintIndexBuilder.minimumKeySize {
                let key = DOSFileFingerprint.key(name: file.name, size: file.size)
                guard seen.insert(key).inserted else { continue }
                let entries = index.entries(forKey: key)
                guard let first = entries.first else { continue }
                let weight = rarity(first.families)
                known += weight
                credit(Set(entries.map { catalog.family(ofRelease: $0.release) }), weight, name: file.name)
                for release in Set(entries.map(\.release)) {
                    releaseWeights[release, default: 0] += weight
                }
            }
            // How well the best release of each game fits the archive.
            let logN = log(Double(catalog.familyCount))
            for (release, matched) in releaseWeights {
                let info = index.releases[release]
                let releaseWeight = Double(info.keyCount) * logN - info.logDFSum
                let fit = matched / max(known + releaseWeight - matched, matched)
                let family = catalog.family(ofRelease: release)
                if let current = fits[family], (current.fit, -current.release) >= (fit, -release) { continue }
                fits[family] = (fit, release)
            }
            for (family, fit) in fits {
                scores[family]? *= 0.5 + 0.5 * fit.fit
            }
        }

        mutating func addLibretroFiles(_ files: [DOSGameEvidence.File]) {
            guard let index = catalog.libretro else { return }
            for file in files {
                guard let crc = file.crc32 else { continue }
                let games = index.gameIndexes(for: DOSFileKey(name: file.name, size: file.size, crc32: crc))
                guard !games.isEmpty else { continue }
                let families = Set(games.map { catalog.family(ofGame: $0) })
                let weight = DOSGameMatcher.exactKeyWeight * rarity(families.count) * (file.isHelper ? DOSGameMatcher.helperFactor : 1)
                known += weight
                credit(families, weight, name: file.name)
                for game in games {
                    libretroGames[catalog.family(ofGame: game), default: []].append(game)
                }
            }
        }

        mutating func addNames(_ files: [DOSGameEvidence.File]) {
            let names = Set(files.filter { $0.depth <= DOSGameMatcher.maxNamedDepth }.map(\.name))
            for name in names.sorted() {
                let families = catalog.families(forName: name)
                guard !families.isEmpty, families.count <= DOSGameMatcher.maxNameFamilies else { continue }
                let weight = DOSGameMatcher.nameWeight * rarity(families.count)
                credit(families.filter { !(matchedNames[$0]?.contains(name) ?? false) }, weight)
            }
        }

        mutating func addArchiveName(_ name: String) {
            let (query, year) = DOSTitleForms.archiveQuery(name)
            guard !query.isEmpty else { return }
            var support: [Int: Double] = [:]
            let exact = known < DOSGameMatcher.contestedEvidence && query.count >= DOSGameMatcher.uncontestedTitleLength
                ? DOSGameMatcher.uncontestedTitleWeight : DOSGameMatcher.exactTitleWeight
            for family in catalog.families(forForm: query) {
                support[family] = exact
            }
            let stem = DOSTitleForms.stem(query)
            if stem.count >= 3, stem != query {
                for family in catalog.families(forForm: stem) {
                    support[family] = max(support[family] ?? 0, DOSGameMatcher.stemTitleWeight)
                }
            }
            for family in scores.keys where support[family] == nil {
                if catalog.forms(of: family).contains(where: { DOSTitleForms.abbreviates(stem, $0) }) {
                    support[family] = DOSGameMatcher.abbreviationWeight
                }
            }
            for (family, weight) in support {
                scores[family, default: 0] += weight
                named.insert(family)
            }
            if let year {
                for family in scores.keys where catalog.families[family].releases.contains(where: { $0.year == year }) {
                    scores[family]? += DOSGameMatcher.yearWeight
                }
            }
        }

        // MARK: - Decision

        func decision() -> DOSGameMatch {
            let ranked = scores
                .map { (family: $0.key, score: $0.value) }
                .sorted { ($1.score, catalog.families[$0.family].title.count, $0.family) < ($0.score, catalog.families[$1.family].title.count, $1.family) }
            let clusters = clustered(Array(ranked.prefix(DOSGameMatcher.clusteredCandidates)))
            let candidates = clusters.prefix(DOSGameMatcher.candidateLimit).map { identity(of: representative(of: $0), score: $0[0].score) }
            guard let top = clusters.first, top[0].score >= DOSGameMatcher.threshold else {
                return DOSGameMatch(identified: nil, candidates: candidates)
            }
            let band = clusters.filter { $0[0].score > top[0].score / DOSGameMatcher.rivalRatio }
            var chosen = top
            if band.count > 1 {
                let supported = band.filter { cluster in cluster.contains { named.contains($0.family) } }
                guard supported.count == 1 else { return DOSGameMatch(identified: nil, candidates: candidates) }
                chosen = supported[0]
            }
            return DOSGameMatch(identified: identity(of: representative(of: chosen), score: chosen[0].score), candidates: candidates)
        }

        /// Related families joined (transitively) among the best ranked;
        /// clusters ordered by their best score.
        private func clustered(_ ranked: [(family: Int, score: Double)]) -> [[(family: Int, score: Double)]] {
            var parent = Array(ranked.indices)
            func root(_ index: Int) -> Int {
                var index = index
                while parent[index] != index { index = parent[index] }
                return index
            }
            for i in ranked.indices {
                for j in 0 ..< i where catalog.related(ranked[i].family, ranked[j].family) {
                    parent[root(i)] = root(j)
                }
            }
            var groups: [Int: [(family: Int, score: Double)]] = [:]
            var order: [Int] = []
            for (index, entry) in ranked.enumerated() {
                let key = root(index)
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(entry)
            }
            return order.compactMap { groups[$0] }
        }

        /// The base game of a cluster: the shortest title close to the best.
        private func representative(of cluster: [(family: Int, score: Double)]) -> Int {
            let best = cluster[0].score
            return cluster
                .filter { $0.score >= DOSGameMatcher.baseTitleShare * best }
                .min { (catalog.families[$0.family].title.count, $0.family) < (catalog.families[$1.family].title.count, $1.family) }?
                .family ?? cluster[0].family
        }

        /// The family's facts from the release that matched best: an exact
        /// libretro file first, then the best fitting collection release.
        /// The year is the earliest its publisher released the game in
        /// (a freeware re-release keeps the original year).
        private func identity(of family: Int, score: Double) -> DOSGameIdentity {
            let releases = catalog.families[family].releases
            let best = bestRelease(of: family) ?? releases.first
            let publisherWord = best?.publisher.flatMap(Self.firstWord)
            let years = releases
                .filter { publisherWord == nil || $0.publisher.flatMap(Self.firstWord) == publisherWord }
                .compactMap(\.year)
            return DOSGameIdentity(
                title: catalog.families[family].title,
                year: years.min() ?? best?.year,
                publisher: best?.publisher,
                genre: best?.genre ?? releases.lazy.compactMap(\.genre).first,
                score: score
            )
        }

        private func bestRelease(of family: Int) -> DOSCatalogRelease? {
            let releases = catalog.families[family].releases
            if let game = libretroGames[family]?.first {
                return releases.first { $0.source == .libretro(game) }
            }
            if let release = fits[family]?.release {
                return releases.first { $0.source == .collection(release) }
            }
            return nil
        }

        private static func firstWord(_ text: String) -> String? {
            TitleSearch.words(text).first
        }
    }
}
