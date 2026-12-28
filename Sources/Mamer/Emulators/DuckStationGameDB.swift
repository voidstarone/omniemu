import Foundation
import SQLite3

/// What DuckStation's game database says about one disc.
struct DuckStationDiscFacts: Equatable, Sendable {
    var genre: String?
    var publisher: String?
    /// Release year, from the database's release date.
    var year: String?
    /// Most players, which may count people taking turns.
    var players: Int?
}

/// Serial/title to genre lookups from DuckStation's GameDB (games.db), which
/// ships inside the app bundle. Read-only SQLite access through the system
/// libsqlite3; the database file stays owned by DuckStation. Recent builds
/// ship no games.db at all, only a `gamedb.yaml`: title-to-serial
/// resolution and each disc's genre, publisher and release year come from
/// that file instead.
@MainActor
final class DuckStationGameDB {
    private let candidates: [URL]
    private let files: FileReading
    private var yamlSerialBySaveName: [String: String]?
    private var yamlFactsBySerial: [String: DuckStationDiscFacts] = [:]
    private var yamlControllersBySerial: [String: Set<String>] = [:]
    private var yamlMultitapBySerial: [String: Bool] = [:]
    /// The games.db connection, opened on first use and kept for every
    /// later lookup (one query per scanned game). `.some(nil)` records
    /// that no candidate was usable, so a missing database is probed once,
    /// not once per game. The connection closes when this object, and so
    /// the last reference to it, goes away.
    private var cachedConnection: GenreConnection??

    init(candidates: [URL], files: FileReading) {
        self.candidates = candidates
        self.files = files
    }

    /// The database of the DuckStation at `executable`.
    static func standard(executable: String, files: FileReading & UserFolderLocating) -> DuckStationGameDB {
        DuckStationGameDB(candidates: standardCandidates(executable: executable, home: files.homeDirectory), files: files)
    }

    /// Candidates derived from a configured emulator executable, covering
    /// both app-bundle and directory installs.
    nonisolated static func standardCandidates(
        executable: String,
        home: URL
    ) -> [URL] {
        let binary = URL(fileURLWithPath: executable)
        let dir = binary.deletingLastPathComponent()
        var candidates = [
            dir.appendingPathComponent("database/games.db"),
            dir.appendingPathComponent("databases/games.db"),
            dir.appendingPathComponent("../Resources/database/games.db"),
            dir.appendingPathComponent("../Resources/databases/games.db"),
            // Current rolling builds: no SQLite database, a gamedb.yaml next
            // to the other bundle resources instead.
            dir.appendingPathComponent("../Resources/gamedb.yaml"),
        ]
        candidates.append(home.appendingPathComponent("Library/Application Support/DuckStation/database/games.db"))
        return candidates.map { $0.standardizedFileURL }
    }

    /// Serial for a disc whose image yields none (chd/pbp), matched against
    /// DuckStation's own game database. `title` is the prettified display
    /// name, `region` the region tag from the file name ("USA"), so
    /// "Point Blank (USA).chd" resolves to the US disc, not the demo or the
    /// PAL one. Matching is exact on the database's saveName first
    /// ("Point Blank (USA)"), then prefix ("Point Blank (USA) (En,Fr)").
    /// Returns nil when the title is ambiguous.
    func serial(title: String?, region: String?) -> String? {
        guard let title, !title.isEmpty else { return nil }
        guard let index = loadYamlSerialIndex() else { return nil }
        let candidate = region.map { "\(title) (\($0))" } ?? title
        let folded = Self.fold(candidate)
        if let serial = index[folded] {
            return serial
        }
        // No region in the file name: "Point Blank" prefix-matches
        // "Point Blank (USA)" but not "Point Blank 2 (USA)". Dictionary
        // order is random per process, so a title that prefix-matches
        // several different discs (US and PAL releases) has no stable
        // answer: only a single distinct serial counts as a match.
        return Self.uniquePrefixMatch(for: folded, in: index)
    }

    /// The one serial whose folded saveName starts with `folded` plus a
    /// space, or nil when none or several distinct serials match.
    nonisolated static func uniquePrefixMatch(for folded: String, in index: [String: String]) -> String? {
        let prefix = folded + " "
        let serials = Set(index.lazy.filter { $0.key.hasPrefix(prefix) }.map(\.value))
        return serials.count == 1 ? serials.first : nil
    }

    nonisolated private static func fold(_ text: String) -> String {
        // No locale: titles must fold the same way on every machine (a
        // Turkish locale would otherwise treat "I" differently).
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Lazily parses the first readable gamedb.yaml candidate into a
    /// folded-saveName to serial map. The file is ~5 MB; parsed once per
    /// provider instance, on first need.
    private func loadYamlSerialIndex() -> [String: String]? {
        if let index = yamlSerialBySaveName {
            return index.isEmpty ? nil : index
        }
        var index: [String: String] = [:]
        for candidate in candidates where candidate.pathExtension.lowercased() == "yaml" {
            if let data = try? files.readData(from: candidate), let text = String(data: data, encoding: .utf8) {
                Self.parseSerialIndex(from: text, into: &index)
                yamlFactsBySerial = Self.parseFacts(from: text)
                yamlControllersBySerial = Self.parseControllers(from: text)
                yamlMultitapBySerial = Self.parseMultitap(from: text)
                break
            }
        }
        yamlSerialBySaveName = index
        return index.isEmpty ? nil : index
    }

    /// Fills `index` with serials keyed by folded saveName (and name) from
    /// gamedb.yaml text. Serial keys look like `SLUS-00481:` at column zero;
    /// entries end at the next such key.
    nonisolated static func parseSerialIndex(from text: String, into index: inout [String: String]) {
        var currentSerial: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(line)
            if line.first?.isWhitespace != true {
                // Any column-zero key opens a new entry; keys that are not
                // disc serials (unknown metadata blocks) end the current one.
                currentSerial = Self.serialKey(in: line)
                continue
            }
            guard let serial = currentSerial else { continue }
            // saveName only: "name" repeats across regions ("Point Blank"
            // for US, EU and JP discs), saveName carries the region suffix.
            if let value = Self.quotedValue(in: line, afterField: "saveName") {
                index[fold(value)] = serial
            }
        }
    }

    /// Each disc's genre, publisher, release year and player count from
    /// gamedb.yaml text, keyed by serial. The fields sit in the entry's nested
    /// `metadata:` block (`    genre: "Platformer / Action"`); entries
    /// with none of them are left out.
    nonisolated static func parseFacts(from text: String) -> [String: DuckStationDiscFacts] {
        var facts: [String: DuckStationDiscFacts] = [:]
        var current: (serial: String, facts: DuckStationDiscFacts)?
        func finish() {
            if let current, current.facts != DuckStationDiscFacts() {
                facts[current.serial] = current.facts
            }
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(line)
            if line.first?.isWhitespace != true {
                finish()
                current = Self.serialKey(in: line).map { ($0, DuckStationDiscFacts()) }
                continue
            }
            guard current != nil else { continue }
            if let genre = Self.quotedValue(in: line, afterField: "genre") {
                // Demo discs are filed under a "** DEMO **" genre.
                current?.facts.genre = genre.contains("*") || genre.isEmpty ? nil : genre
            } else if let publisher = Self.quotedValue(in: line, afterField: "publisher") {
                current?.facts.publisher = publisher.isEmpty ? nil : publisher
            } else if let date = Self.quotedValue(in: line, afterField: "releaseDate"), date.count >= 4 {
                current?.facts.year = String(date.prefix(4))
            } else if let players = Self.number(in: line, afterField: "maxPlayers"), players > 0 {
                current?.facts.players = players
            }
        }
        finish()
        return facts
    }

    /// Controller types the disc supports, by DuckStation's own type names
    /// ("GunCon", "Justifier", "DigitalController"), or nil when the
    /// database does not say.
    func controllers(serial: String) -> Set<String>? {
        _ = loadYamlSerialIndex()
        return yamlControllersBySerial[serial.uppercased()]
    }

    /// Each disc's `controllers:` list from gamedb.yaml text, keyed by
    /// serial. The list items sit below the two-space field, up to the
    /// entry's next field.
    nonisolated static func parseControllers(from text: String) -> [String: Set<String>] {
        var controllers: [String: Set<String>] = [:]
        var currentSerial: String?
        var inList = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(line)
            if line.first?.isWhitespace != true {
                currentSerial = Self.serialKey(in: line)
                inList = false
                continue
            }
            guard let serial = currentSerial else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- ") {
                guard inList else { continue }
                controllers[serial, default: []].insert(trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces))
            } else {
                inList = trimmed == "controllers:"
            }
        }
        return controllers
    }

    /// Whether the disc takes a multitap, or nil when the database does
    /// not say.
    func supportsMultitap(serial: String) -> Bool? {
        _ = loadYamlSerialIndex()
        return yamlMultitapBySerial[serial.uppercased()]
    }

    /// Each disc's `multitap:` field from gamedb.yaml text, keyed by serial.
    nonisolated static func parseMultitap(from text: String) -> [String: Bool] {
        var multitap: [String: Bool] = [:]
        var currentSerial: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.first?.isWhitespace != true {
                currentSerial = Self.serialKey(in: String(line))
            } else if let serial = currentSerial {
                switch line.trimmingCharacters(in: .whitespaces) {
                case "multitap: true": multitap[serial] = true
                case "multitap: false": multitap[serial] = false
                default: break
                }
            }
        }
        return multitap
    }

    /// gamedb.yaml text as a searchable catalog (Get Info's Find Match):
    /// each disc under its saveName, which carries the region ("Point
    /// Blank (USA)"), or its plain name when it has none.
    nonisolated static func catalogEntries(_ text: String) -> [DiscCatalogEntry] {
        var entries: [DiscCatalogEntry] = []
        var current: (serial: String, name: String?, saveName: String?)?
        func finish() {
            if let current, let title = current.saveName ?? current.name {
                entries.append(DiscCatalogEntry(serial: current.serial, title: title))
            }
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(line)
            if line.first?.isWhitespace != true {
                finish()
                current = Self.serialKey(in: line).map { ($0, nil, nil) }
                continue
            }
            // Only the entry's own two-space fields; nested blocks such as
            // metadata carry fields of their own.
            guard current != nil, line.hasPrefix("  "), !line.hasPrefix("   ") else { continue }
            if let name = Self.quotedValue(in: line, afterField: "name") {
                current?.name = name
            } else if let saveName = Self.quotedValue(in: line, afterField: "saveName") {
                current?.saveName = saveName
            }
        }
        finish()
        return entries
    }

    /// "SLUS-00481:" at column zero, or nil. Accepts any four-letter disc
    /// prefix with 3-5 digits (SLUS/SLES/SCES/SLPM/SLPS/PBPX/...).
    nonisolated private static func serialKey(in line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix(":"), trimmed.count >= 10, trimmed.count <= 13 else { return nil }
        let key = String(trimmed.dropLast())
        let prefix = key.prefix(4)
        let rest = key.dropFirst(4)
        guard prefix.allSatisfy(\.isLetter), prefix.allSatisfy(\.isUppercase),
              rest.hasPrefix("-") else { return nil }
        let digits = rest.dropFirst()
        guard digits.count >= 3, digits.allSatisfy(\.isNumber) else { return nil }
        return key
    }

    /// `saveName: "Point Blank (USA)"` -> "Point Blank (USA)", or nil when
    /// the line does not carry that field.
    nonisolated private static func quotedValue(in line: String, afterField field: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(field + ":") else { return nil }
        let rest = trimmed.dropFirst(field.count + 1).trimmingCharacters(in: .whitespaces)
        guard rest.count >= 2, rest.hasPrefix("\""), rest.hasSuffix("\"") else { return nil }
        return String(rest.dropFirst().dropLast())
    }

    /// `maxPlayers: 2` -> 2, or nil when the line does not carry that field.
    nonisolated private static func number(in line: String, afterField field: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(field + ":") else { return nil }
        return Int(trimmed.dropFirst(field.count + 1).trimmingCharacters(in: .whitespaces))
    }

    /// Genre for a disc serial ("SLUS-01234") or display title. Serial match
    /// wins; title matching is case-insensitive, exact first then prefix
    /// (GameDB titles carry region suffixes like " (USA)"). games.db
    /// first; gamedb.yaml knows discs by serial only.
    func genre(serial: String?, title: String?) -> String? {
        facts(serial: serial, title: title).genre
    }

    /// Everything the database knows about the disc.
    func facts(serial: String?, title: String?) -> DuckStationDiscFacts {
        let serialValue = serial?.uppercased() ?? ""
        let titleValue = title ?? ""
        guard !serialValue.isEmpty || !titleValue.isEmpty else { return DuckStationDiscFacts() }
        var facts = DuckStationDiscFacts()
        if !serialValue.isEmpty {
            // Parses gamedb.yaml on first need; the facts come with it.
            _ = loadYamlSerialIndex()
            facts = yamlFactsBySerial[serialValue] ?? DuckStationDiscFacts()
        }
        if let sqliteGenre = connection()?.genre(serial: serialValue, title: titleValue) {
            facts.genre = sqliteGenre
        }
        return facts
    }

    private func connection() -> GenreConnection? {
        if let cached = cachedConnection {
            return cached
        }
        let opened = GenreConnection.open(candidates: candidates)
        cachedConnection = .some(opened)
        return opened
    }
}

/// One open read-only games.db, with the genre query prepared once.
/// Owns the sqlite handles and releases them in `deinit`.
private final class GenreConnection {
    private static let genreSQL = """
        SELECT genre FROM games
        WHERE code = ?1 OR lower(title) = lower(?2) OR lower(title) LIKE lower(?2) || '%'
        ORDER BY CASE WHEN code = ?1 THEN 0 WHEN lower(title) = lower(?2) THEN 1 ELSE 2 END
        LIMIT 1
        """

    private let db: OpaquePointer
    private var statement: OpaquePointer?

    private init(db: OpaquePointer) {
        self.db = db
    }

    deinit {
        sqlite3_finalize(statement)
        sqlite3_close(db)
    }

    /// Opens the first candidate database that has a `genre` column, so a
    /// schema drift in a newer DuckStation degrades to nil instead of a
    /// query error. sqlite3_open_v2 with SQLITE_OPEN_READONLY on a
    /// directory returns an error, which skips bad candidates safely.
    static func open(candidates: [URL]) -> GenreConnection? {
        for candidate in candidates {
            var db: OpaquePointer?
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
            guard sqlite3_open_v2(candidate.path, &db, flags, nil) == SQLITE_OK, let db else {
                // SQLite allocates a handle even when the open fails; it
                // must still be closed (closing nil is a harmless no-op).
                sqlite3_close(db)
                continue
            }
            if hasGenreColumn(db) {
                return GenreConnection(db: db)
            }
            sqlite3_close(db)
        }
        return nil
    }

    func genre(serial: String, title: String) -> String? {
        guard let statement = preparedStatement() else { return nil }
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, serial, -1, transient)
        sqlite3_bind_text(statement, 2, title, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0) else { return nil }
        let genre = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
        return genre.isEmpty ? nil : genre
    }

    private func preparedStatement() -> OpaquePointer? {
        if statement == nil {
            guard sqlite3_prepare_v2(db, Self.genreSQL, -1, &statement, nil) == SQLITE_OK else {
                statement = nil
                return nil
            }
        }
        return statement
    }

    private static func hasGenreColumn(_ db: OpaquePointer) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(games)", -1, &statement, nil) == SQLITE_OK else {
            return false
        }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 1) else { continue }
            if String(cString: text) == "genre" {
                return true
            }
        }
        return false
    }
}
