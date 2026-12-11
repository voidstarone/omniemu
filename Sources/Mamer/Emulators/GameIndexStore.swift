import Foundation

/// Serial-to-title mappings read from a PCSX2 GameIndex.yaml. The file ships
/// inside the PCSX2 app bundle (Contents/Resources) and with directory
/// builds (next to the binary), so the emulator keeps the data current.
final class GameIndexStore {
    /// One disc's entry. Only the fields Mamer reads.
    struct Entry: Equatable {
        let serial: String
        let name: String
        /// English name of a Japanese or Korean release.
        var nameEN: String?
        /// PCSX2's region code: "NTSC-U", "PAL-M5", "NTSC-J".
        var region: String?
    }

    private var index: Index?

    /// Where to look for GameIndex.yaml, in probe order.
    private let candidates: [URL]
    private let fs: FileSystem

    init(candidates: [URL], fs: FileSystem = DefaultFileSystem()) {
        self.candidates = candidates
        self.fs = fs
    }

    /// Candidates derived from a configured emulator executable, covering
    /// both app-bundle and directory installs.
    static func standardCandidates(executable: String) -> [URL] {
        let binary = URL(fileURLWithPath: executable)
        let dir = binary.deletingLastPathComponent()
        return [
            dir.appendingPathComponent("GameIndex.yaml"),
            dir.appendingPathComponent("Resources/GameIndex.yaml"),
            dir.deletingLastPathComponent().appendingPathComponent("Resources/GameIndex.yaml"),
        ]
    }

    func title(for serial: String) -> String? {
        loadedIndex().titles[serial]
    }

    /// Serial for a disc whose image yields none (chd, cso): the entry
    /// named `title`, from the release `region` names ("Europe", as
    /// `DiscNaming.region` gives it). See `Index.serial(title:region:)`.
    func serial(title: String, region: String?) -> String? {
        loadedIndex().serial(title: title, region: region)
    }

    private func loadedIndex() -> Index {
        if let index { return index }
        let entries = candidates.lazy
            .compactMap { [fs] in try? fs.readData(from: $0) }
            .compactMap { String(data: $0, encoding: .utf8) }
            .compactMap(Self.parseEntries)
            .first ?? []
        let loaded = Index(entries: entries)
        index = loaded
        return loaded
    }

    /// The file's discs as a searchable catalog (Get Info's Find Match).
    nonisolated static func catalogEntries(_ text: String) -> [DiscCatalogEntry] {
        (parseEntries(text) ?? []).map { entry in
            DiscCatalogEntry(
                serial: entry.serial,
                title: entry.name,
                alternateTitle: entry.nameEN.flatMap { $0.caseInsensitiveCompare(entry.name) == .orderedSame ? nil : $0 },
                region: entry.region
            )
        }
    }

    /// Serial -> title, for callers that only need names.
    nonisolated static func parse(_ text: String) -> [String: String]? {
        parseEntries(text).map { entries in
            Dictionary(entries.map { ($0.serial, $0.name) }, uniquingKeysWith: { _, last in last })
        }
    }

    /// Line-oriented parser for the GameIndex.yaml shape:
    ///
    ///     SCES-50000:
    ///       name: "Virtua Fighter 4"
    ///       region: "PAL-E"
    ///
    /// Only top-level serial keys and their `name`, `name-en` and `region`
    /// lines are read; nested compatibility metadata is skipped. Entries
    /// come back in file order; ones without a name are dropped.
    nonisolated static func parseEntries(_ text: String) -> [Entry]? {
        var entries: [Entry] = []
        var current: (serial: String, name: String?, nameEN: String?, region: String?)?
        var sawEntry = false

        func finish() {
            if let current, let name = current.name {
                entries.append(Entry(serial: current.serial, name: name, nameEN: current.nameEN, region: current.region))
            }
            current = nil
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("---") { continue }

            let leading = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            if leading == 0 {
                // Top-level key: "SLUS-20915:" or a YAML document marker.
                finish()
                if line.hasSuffix(":"), let serial = DiscSerial.fromAny(String(line.dropLast())) {
                    current = (serial, nil, nil, nil)
                    sawEntry = true
                }
                continue
            }
            guard var entry = current else { continue }
            if line.hasPrefix("name:"), let name = parseQuoted(line.dropFirst(5)) {
                entry.name = name
            } else if line.hasPrefix("name-en:") {
                entry.nameEN = parseQuoted(line.dropFirst(8))
            } else if line.hasPrefix("region:") {
                entry.region = parseQuoted(line.dropFirst(7))
            }
            current = entry
        }
        finish()
        return sawEntry ? entries : nil
    }

    /// The quoted value of a field, any trailing comment ignored:
    /// ` "Devil May Cry" # note` -> "Devil May Cry".
    private nonisolated static func parseQuoted(_ fragment: Substring) -> String? {
        let trimmed = fragment.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("\""), let close = trimmed.dropFirst().firstIndex(of: "\"") else { return nil }
        return String(trimmed[trimmed.index(after: trimmed.startIndex) ..< close])
    }
}

extension GameIndexStore {
    /// The parsed file, keyed both ways.
    struct Index {
        let titles: [String: String]
        /// Folded title -> entries with that name, in file order.
        private let byTitle: [String: [Entry]]

        init(entries: [Entry]) {
            titles = Dictionary(entries.map { ($0.serial, $0.name) }, uniquingKeysWith: { _, last in last })
            var byTitle: [String: [Entry]] = [:]
            for entry in entries {
                let keys = Set([entry.name, entry.nameEN].compactMap { $0 }.map(TitleSearch.key))
                for key in keys where !key.isEmpty {
                    byTitle[key, default: []].append(entry)
                }
            }
            self.byTitle = byTitle
        }

        /// The serial of the release named `title` ("Bloodrayne (Eu)" and
        /// "BloodRayne" match alike: case, punctuation, "the" and tags in
        /// parentheses are ignored). Square-bracket tags count: the index
        /// marks demos and single discs that way ("Devil May Cry [Demo]"). Of several releases, the one from
        /// `region` wins, else the US one; within a region the
        /// multi-language or English release ("PAL-M5", "PAL-E") wins over
        /// single-language ones. Any of them names the same game, so the
        /// pick only decides which region's cover is shown.
        func serial(title: String, region: String?) -> String? {
            guard let releases = byTitle[TitleSearch.key(title)] else { return nil }
            let wanted = region.flatMap(Self.regionFamily) ?? "NTSC-U"
            return releases.enumerated().min { lhs, rhs in
                Self.rank(lhs.element, lhs.offset, wanted: wanted) < Self.rank(rhs.element, rhs.offset, wanted: wanted)
            }?.element.serial
        }

        /// Lower is better: right region, then a broad release, then file order.
        private static func rank(_ entry: Entry, _ position: Int, wanted: String) -> (Int, Int, Int) {
            let code = entry.region ?? ""
            let inRegion = code.hasPrefix(wanted) ? 0 : 1
            let broad = code == wanted || code.hasPrefix("PAL-M") || code == "PAL-E" ? 0 : 1
            return (inRegion, broad, position)
        }

        /// Redump region name -> the prefix of PCSX2's region codes.
        private static func regionFamily(_ region: String) -> String? {
            switch region {
            case "USA", "Canada": return "NTSC-U"
            case "Japan": return "NTSC-J"
            case "Korea": return "NTSC-K"
            case "Asia", "China": return "NTSC-C"
            case "World", "Unknown": return nil
            default: return "PAL"
            }
        }
    }
}
