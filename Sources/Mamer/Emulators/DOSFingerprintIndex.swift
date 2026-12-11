import Foundation

/// A file's identity for the fingerprint index: its upper-cased base name
/// and size, hashed to 64 bits (FNV-1a, stable across launches, unlike
/// `Hasher`). Name and size are what an unpacked game folder yields
/// without reading its files; a zip's directory has them too.
enum DOSFileFingerprint {
    static func key(name: String, size: UInt64) -> UInt64 {
        var hash = fnv(name: name)
        hash = (hash ^ 0) &* prime
        var remaining = size
        for _ in 0 ..< 8 {
            hash = (hash ^ (remaining & 0xFF)) &* prime
            remaining >>= 8
        }
        return hash
    }

    /// A file name alone, for the program-name signal.
    static func name(_ name: String) -> UInt64 {
        fnv(name: name)
    }

    private static let offsetBasis: UInt64 = 0xCBF2_9CE4_8422_2325
    private static let prime: UInt64 = 0x0000_0100_0000_01B3

    private static func fnv(name: String) -> UInt64 {
        var hash = offsetBasis
        for byte in name.uppercased().utf8 {
            hash = (hash ^ UInt64(byte)) &* prime
        }
        return hash
    }
}

/// The Total DOS Collection's game releases reduced to what identifies
/// them: per release its rarest files (name + size), and the names of
/// its programs and large data files. Rarity is counted in title
/// families (a game's releases, demos included, share one), so a file
/// every version of Doom carries still points at Doom alone.
struct DOSFingerprintIndex: Sendable, Equatable {
    struct Release: Codable, Equatable, Sendable {
        var title: String
        var year: String?
        var publisher: String?
        var genre: String?
        var isDemo: Bool
        /// How many identifying files the index keeps for it.
        var keyCount: Int
        /// Sum of ln(df) over those files, so the release's total weight
        /// can be computed against any catalog size:
        /// keyCount * ln(N) - logDFSum.
        var logDFSum: Double
    }

    /// One identifying file of a release, and in how many title families
    /// the file appears.
    struct KeyEntry: Equatable, Sendable {
        let release: Int
        let families: Int
    }

    let releases: [Release]
    /// Title families the collection lists.
    let familyCount: Int
    /// Sorted, with `keyReleases` and `keyFamilies` alongside.
    private let keyHashes: [UInt64]
    private let keyReleases: [UInt32]
    private let keyFamilies: [UInt16]
    /// Sorted, with `nameReleases` alongside: one release per family a
    /// name appears in.
    private let nameHashes: [UInt64]
    private let nameReleases: [UInt32]

    init(
        releases: [Release],
        familyCount: Int,
        keys: [(hash: UInt64, release: UInt32, families: UInt16)],
        names: [(hash: UInt64, release: UInt32)]
    ) {
        self.releases = releases
        self.familyCount = familyCount
        let sortedKeys = keys.sorted { ($0.hash, $0.release) < ($1.hash, $1.release) }
        keyHashes = sortedKeys.map(\.hash)
        keyReleases = sortedKeys.map(\.release)
        keyFamilies = sortedKeys.map(\.families)
        let sortedNames = names.sorted { ($0.hash, $0.release) < ($1.hash, $1.release) }
        nameHashes = sortedNames.map(\.hash)
        nameReleases = sortedNames.map(\.release)
    }

    var isEmpty: Bool { releases.isEmpty }

    /// The releases that keep a file of this name and size.
    func entries(forKey key: UInt64) -> [KeyEntry] {
        Self.equalRange(of: key, in: keyHashes).map { KeyEntry(release: Int(keyReleases[$0]), families: Int(keyFamilies[$0])) }
    }

    /// One release per title family that has a program or large file of
    /// this name.
    func releases(forName name: UInt64) -> [Int] {
        Self.equalRange(of: name, in: nameHashes).map { Int(nameReleases[$0]) }
    }

    private static func equalRange(of value: UInt64, in sorted: [UInt64]) -> Range<Int> {
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < value { low = middle + 1 } else { high = middle }
        }
        var end = low
        while end < sorted.count, sorted[end] == value { end += 1 }
        return low ..< end
    }
}

extension DOSFingerprintIndex: Codable {
    private enum CodingKeys: String, CodingKey {
        case releases, familyCount, keyHashes, keyReleases, keyFamilies, nameHashes, nameReleases
    }

    /// The tables travel as raw bytes (host order: the cache never leaves
    /// the Mac); a binary property list keeps them compact.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        releases = try container.decode([Release].self, forKey: .releases)
        familyCount = try container.decode(Int.self, forKey: .familyCount)
        keyHashes = Self.array(try container.decode(Data.self, forKey: .keyHashes))
        keyReleases = Self.array(try container.decode(Data.self, forKey: .keyReleases))
        keyFamilies = Self.array(try container.decode(Data.self, forKey: .keyFamilies))
        nameHashes = Self.array(try container.decode(Data.self, forKey: .nameHashes))
        nameReleases = Self.array(try container.decode(Data.self, forKey: .nameReleases))
        guard keyHashes.count == keyReleases.count, keyHashes.count == keyFamilies.count,
              nameHashes.count == nameReleases.count else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "fingerprint tables differ in length"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(releases, forKey: .releases)
        try container.encode(familyCount, forKey: .familyCount)
        try container.encode(Self.data(keyHashes), forKey: .keyHashes)
        try container.encode(Self.data(keyReleases), forKey: .keyReleases)
        try container.encode(Self.data(keyFamilies), forKey: .keyFamilies)
        try container.encode(Self.data(nameHashes), forKey: .nameHashes)
        try container.encode(Self.data(nameReleases), forKey: .nameReleases)
    }

    private static func data<Element>(_ array: [Element]) -> Data {
        array.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private static func array<Element>(_ data: Data) -> [Element] {
        let count = data.count / MemoryLayout<Element>.stride
        return [Element](unsafeUninitializedCapacity: count) { buffer, initialized in
            _ = data.copyBytes(to: buffer)
            initialized = count
        }
    }
}

/// Collects the dat's releases and reduces them to a `DOSFingerprintIndex`.
struct DOSFingerprintIndexBuilder {
    /// Smaller files (configs, tiny batch files) are too alike across games.
    static let minimumKeySize: UInt64 = 1024
    /// Program names, and data files at least this large, feed the name
    /// signal: a different version of a game keeps their names.
    static let minimumNamedDataSize: UInt64 = 64 * 1024
    /// A file in more title families than this (DOS4GW.EXE, sound
    /// drivers) says nothing about which game it is.
    static let maxKeyFamilies = 50
    /// A name in more families than this is as common.
    static let maxNameFamilies = 30
    /// The rarest files kept per release: plenty to identify it, and the
    /// index stays around ten megabytes.
    static let keysPerRelease = 48

    private struct Pending {
        var release: DOSCenterRelease
        var family: Int
        var keys: [UInt64]
        var names: [UInt64]
    }

    private var pending: [Pending] = []
    private var familyByKey: [String: Int] = [:]

    mutating func add(_ release: DOSCenterRelease, files: [DOSCenterDatParser.File]) {
        // A compilation holds whole games; matching it would name the
        // bundle, never the game.
        guard !release.isCompilation else { return }
        let key = DOSTitleForms.familyKey(release.title)
        guard !key.isEmpty else { return }
        let family = familyByKey[key] ?? {
            let next = familyByKey.count
            familyByKey[key] = next
            return next
        }()
        var keys: Set<UInt64> = []
        var names: Set<UInt64> = []
        for file in files {
            if file.size >= Self.minimumKeySize { keys.insert(DOSFileFingerprint.key(name: file.name, size: file.size)) }
            if file.size >= Self.minimumNamedDataSize || DOSProgramPicker.programExtensions.contains((file.name as NSString).pathExtension.lowercased()) {
                names.insert(DOSFileFingerprint.name(file.name))
            }
        }
        pending.append(Pending(release: release, family: family, keys: Array(keys), names: Array(names)))
    }

    func build() -> DOSFingerprintIndex {
        let keyFamilies = Self.familyCounts(pending.flatMap { item in item.keys.map { ($0, item.family) } })
        let nameFamilies = Self.familyCounts(pending.flatMap { item in item.names.map { ($0, item.family) } })

        var releases: [DOSFingerprintIndex.Release] = []
        var keys: [(hash: UInt64, release: UInt32, families: UInt16)] = []
        var names: [(hash: UInt64, release: UInt32)] = []
        var namedFamilies: Set<[UInt64]> = []
        for (index, item) in pending.enumerated() {
            let kept = item.keys
                .compactMap { key in keyFamilies[key].map { (key: key, families: $0) } }
                .filter { $0.families <= Self.maxKeyFamilies }
                .sorted { ($0.families, $0.key) < ($1.families, $1.key) }
                .prefix(Self.keysPerRelease)
            for entry in kept {
                keys.append((entry.key, UInt32(index), UInt16(entry.families)))
            }
            for name in item.names where (nameFamilies[name] ?? .max) <= Self.maxNameFamilies {
                // One entry per (name, family) is enough to count families.
                if namedFamilies.insert([name, UInt64(item.family)]).inserted {
                    names.append((name, UInt32(index)))
                }
            }
            releases.append(DOSFingerprintIndex.Release(
                title: item.release.title,
                year: item.release.year,
                publisher: item.release.publisher,
                genre: item.release.genre,
                isDemo: item.release.isDemo,
                keyCount: kept.count,
                logDFSum: kept.reduce(0) { $0 + log(Double($1.families)) }
            ))
        }
        return DOSFingerprintIndex(releases: releases, familyCount: familyByKey.count, keys: keys, names: names)
    }

    /// Distinct families per hash, by sorting (hash, family) pairs.
    private static func familyCounts(_ pairs: [(UInt64, Int)]) -> [UInt64: Int] {
        let sorted = pairs.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        var counts: [UInt64: Int] = [:]
        counts.reserveCapacity(sorted.count)
        var previous: (UInt64, Int)?
        for pair in sorted where previous.map({ $0 != pair }) ?? true {
            counts[pair.0, default: 0] += 1
            previous = pair
        }
        return counts
    }
}
