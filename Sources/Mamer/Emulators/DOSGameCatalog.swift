import Foundation

/// One release of a DOS game from either catalog.
struct DOSCatalogRelease: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// Index into `DOSGameIndex.games`.
        case libretro(Int)
        /// Index into `DOSFingerprintIndex.releases`.
        case collection(Int)
    }

    var title: String
    var year: String?
    var publisher: String?
    var genre: String?
    var source: Source
}

/// A game as the two catalogs know it together: every release, from
/// either, whose title folds to the same family key ("Lemmings",
/// "Lemmings (Demo)").
struct DOSCatalogFamily: Equatable, Sendable {
    let key: String
    /// libretro's spelling when it has one (it is the libretro-thumbnails
    /// image name), else the collection's.
    var title: String
    var releases: [DOSCatalogRelease]
}

/// libretro's DOS dat and the Total DOS Collection's fingerprints joined
/// by title, with the lookups the matcher needs: by archive-name form and
/// by program name. Built once per scan from the cached indexes; either
/// may be missing.
struct DOSGameCatalog: Sendable {
    let libretro: DOSGameIndex?
    let fingerprints: DOSFingerprintIndex?
    let families: [DOSCatalogFamily]

    private let familyOfGame: [Int]
    private let familyOfRelease: [Int]
    private let familiesByForm: [String: [Int]]
    private let formsOfFamily: [[String]]
    /// libretro's program names; the collection's are in `fingerprints`.
    private let libretroFamiliesByName: [UInt64: [Int]]

    init(libretro: DOSGameIndex?, fingerprints: DOSFingerprintIndex?) {
        self.libretro = libretro
        self.fingerprints = fingerprints
        var families: [DOSCatalogFamily] = []
        var familyByKey: [String: Int] = [:]
        func family(for release: DOSCatalogRelease) -> Int {
            let key = DOSTitleForms.familyKey(release.title)
            if let existing = familyByKey[key] {
                families[existing].releases.append(release)
                return existing
            }
            familyByKey[key] = families.count
            families.append(DOSCatalogFamily(key: key, title: release.title, releases: [release]))
            return families.count - 1
        }
        var libretroNames: [UInt64: Set<Int>] = [:]
        familyOfGame = (libretro?.games ?? []).enumerated().map { index, game in
            let id = family(for: DOSCatalogRelease(title: game.title, year: game.year, publisher: game.developer, genre: game.genre, source: .libretro(index)))
            for file in game.files where DOSProgramPicker.programExtensions.contains((file.name as NSString).pathExtension.lowercased()) {
                libretroNames[DOSFileFingerprint.name(file.name), default: []].insert(id)
            }
            return id
        }
        familyOfRelease = (fingerprints?.releases ?? []).enumerated().map { index, release in
            family(for: DOSCatalogRelease(title: release.title, year: release.year, publisher: release.publisher, genre: release.genre, source: .collection(index)))
        }
        for index in families.indices {
            families[index].title = Self.displayTitle(families[index].releases)
        }
        var familiesByForm: [String: [Int]] = [:]
        formsOfFamily = families.enumerated().map { index, family in
            guard !family.key.isEmpty else { return [] }
            let forms = Set(family.releases.map(\.title)).reduce(into: Set<String>()) { $0.formUnion(DOSTitleForms.archiveForms(of: $1)) }
            for form in forms { familiesByForm[form, default: []].append(index) }
            return forms.sorted()
        }
        self.families = families
        self.familiesByForm = familiesByForm
        libretroFamiliesByName = libretroNames.mapValues { $0.sorted() }
    }

    var isEmpty: Bool { families.isEmpty }

    /// Changes whenever the catalog could match differently: a new dat,
    /// new fingerprints or new matcher rules.
    var stamp: String { Self.stamp(libretro: libretro, fingerprints: fingerprints) }

    static func stamp(libretro: DOSGameIndex?, fingerprints: DOSFingerprintIndex?) -> String {
        let dat = libretro.map { "\($0.games.count)-\($0.games.last?.title ?? "")" } ?? "none"
        let collection = fingerprints.map { "\($0.releases.count)-\($0.releases.last?.title ?? "")" } ?? "none"
        return "matcher\(DOSGameMatcher.version)|\(dat)|\(collection)"
    }

    /// Title families both catalogs list, the N of every rarity weight.
    var familyCount: Int { max(families.count, 1) }

    func family(ofGame index: Int) -> Int { familyOfGame[index] }

    func family(ofRelease index: Int) -> Int { familyOfRelease[index] }

    func families(forForm form: String) -> [Int] { familiesByForm[form] ?? [] }

    func forms(of family: Int) -> [String] { formsOfFamily[family] }

    /// Families with a program (or, in the collection, a large data file)
    /// of this name.
    func families(forName name: String) -> Set<Int> {
        let hash = DOSFileFingerprint.name(name)
        var found = Set(libretroFamiliesByName[hash] ?? [])
        for release in fingerprints?.releases(forName: hash) ?? [] {
            found.insert(familyOfRelease[release])
        }
        return found
    }

    /// Whether one family's title extends the other's ("Carmageddon",
    /// "Carmageddon: Splat Pack"): they are rivals for no archive.
    func related(_ a: Int, _ b: Int) -> Bool {
        let first = families[a].key
        let second = families[b].key
        guard !first.isEmpty, !second.isEmpty else { return a == b }
        return first == second || first.hasPrefix(second + " ") || second.hasPrefix(first + " ")
    }

    /// libretro's untagged spelling first ("Lemmings", not "Lemmings
    /// (Demo)"), then its tagged one, then the collection's.
    private static func displayTitle(_ releases: [DOSCatalogRelease]) -> String {
        let libretro = releases.filter { if case .libretro = $0.source { return true } else { return false } }.map(\.title)
        if let plain = libretro.filter({ !$0.contains("(") }).min(by: shorter) { return plain }
        if let tagged = libretro.min(by: shorter) {
            return tagged.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
        }
        return releases.map(\.title).min(by: shorter) ?? ""
    }

    private static func shorter(_ a: String, _ b: String) -> Bool {
        (a.count, a) < (b.count, b)
    }
}
