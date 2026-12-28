import Foundation

/// One game block from a libretro RDB database file. RetroArch ships these
/// per system (database/rdb/*.rdb); each block carries the game's name,
/// description, rom file name, crc and a genre string.
struct RetroArchDatabase: Sendable {
    struct Entry: Sendable {
        let name: String
        let description: String
        let romName: String?
        let crc: String?
        let genre: String?
    }

    let entries: [Entry]

    /// Lookup tables over `entries`, built once. Each maps a key to the
    /// index of the FIRST entry carrying it, the same entry a linear scan
    /// in file order would find, so lookups stay O(1) per playlist item
    /// instead of scanning (and lowercasing) every entry.
    private let indexByCRC: [String: Int]
    /// Lowercased rom file name, extension included.
    private let indexByRomFileName: [String: Int]
    /// Lowercased rom file name without its extension.
    private let indexByRomStem: [String: Int]
    /// Lowercased name or description (either may match a playlist label).
    private let indexByName: [String: Int]

    init(entries: [Entry]) {
        self.entries = entries
        var byCRC: [String: Int] = [:]
        var byRomFileName: [String: Int] = [:]
        var byRomStem: [String: Int] = [:]
        var byName: [String: Int] = [:]
        for (index, entry) in entries.enumerated() {
            if let crc = entry.crc, byCRC[crc] == nil {
                byCRC[crc] = index
            }
            if let romName = entry.romName?.lowercased() {
                if byRomFileName[romName] == nil {
                    byRomFileName[romName] = index
                }
                let stem = (romName as NSString).deletingPathExtension
                if byRomStem[stem] == nil {
                    byRomStem[stem] = index
                }
            }
            for label in [entry.name.lowercased(), entry.description.lowercased()] where byName[label] == nil {
                byName[label] = index
            }
        }
        indexByCRC = byCRC
        indexByRomFileName = byRomFileName
        indexByRomStem = byRomStem
        indexByName = byName
    }

    /// Parses the libretro RDB text format. A block starts at a `game (`
    /// line and ends at a line that is exactly `)`; system headers and
    /// wrapper braces are skipped.
    nonisolated static func parse(_ text: String) -> RetroArchDatabase {
        var entries: [Entry] = []
        var inGame = false
        var name: String?
        var description: String?
        var romName: String?
        var crc: String?
        var genre: String?

        func flush() {
            if inGame, let name {
                entries.append(Entry(
                    name: name,
                    description: description ?? name,
                    romName: romName,
                    crc: crc,
                    genre: genre
                ))
            }
            inGame = false
            name = nil
            description = nil
            romName = nil
            crc = nil
            genre = nil
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "game (" {
                flush()
                inGame = true
                continue
            }
            guard inGame else { continue }
            if line == ")" {
                flush()
                continue
            }
            if line.hasPrefix("name "), let quoted = quotedValue(in: line.dropFirst(5)) {
                name = quoted
            } else if line.hasPrefix("description "), let quoted = quotedValue(in: line.dropFirst(12)) {
                description = quoted
            } else if line.hasPrefix("genre "), let quoted = quotedValue(in: line.dropFirst(6)) {
                genre = quoted
            } else if line.hasPrefix("rom ("), line.hasSuffix(")") {
                let rom = line.dropFirst(5).dropLast(1)
                if let quoted = quotedValue(in: rom) {
                    romName = quoted
                }
                if let match = String(rom).firstMatch(of: /\bcrc\s+([0-9A-Fa-fx]+)\b/) {
                    crc = normalizedCRC(String(match.1))
                }
            }
        }
        flush()
        return RetroArchDatabase(entries: entries)
    }

    /// Genre for a playlist item, matched by crc first, then by rom file
    /// name, then by display name (playlist labels mirror RDB names). The
    /// first tier that finds an entry decides, even when that entry has no
    /// genre.
    func genre(forName name: String, romFileName: String?, crc32: String?) -> String? {
        if let crc32, let index = indexByCRC[Self.normalizedCRC(crc32)] {
            return entries[index].genre
        }
        if let romFileName {
            let byFileName = indexByRomFileName[romFileName.lowercased()]
            let byStem = indexByRomStem[(romFileName as NSString).deletingPathExtension.lowercased()]
            // A scan in file order takes whichever entry comes first.
            if let index = [byFileName, byStem].compactMap({ $0 }).min() {
                return entries[index].genre
            }
        }
        return indexByName[name.lowercased()].flatMap { entries[$0].genre }
    }

    // MARK: - Helpers

    /// The first double-quoted string in `fragment`.
    private nonisolated static func quotedValue(in fragment: Substring) -> String? {
        guard let start = fragment.firstIndex(of: "\"") else { return nil }
        let rest = fragment[fragment.index(after: start)...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// "E8E10583", "e8e10583", "0xe8e10583" and playlist "E8E10583|crc" all
    /// normalize to the plain 8-digit hex the RDB stores.
    private nonisolated static func normalizedCRC(_ raw: String) -> String {
        var value = raw.lowercased()
        if let bar = value.firstIndex(of: "|") {
            value = String(value[..<bar])
        }
        if value.hasPrefix("0x") {
            value = String(value.dropFirst(2))
        }
        return value
    }
}

/// Loads `*.rdb` files from the RetroArch install, cached per database name.
/// Mirrors `GameIndexStore`: candidate paths derive from the emulator
/// executable, and the real database files stay owned by RetroArch.
@MainActor
final class RetroArchDatabaseStore {
    private let executable: String
    private let fs: FileSystem
    private let home: URL
    private var databases: [String: RetroArchDatabase] = [:]

    init(executable: String, fs: FileSystem, home: URL) {
        self.executable = executable
        self.fs = fs
        self.home = home
    }

    /// Directory candidates the RDB files live under, most likely first.
    /// RetroArch puts them next to the binary or in its Resources dir;
    /// user-supplied databases land in Application Support.
    nonisolated static func standardDirectories(
        executable: String,
        home: URL
    ) -> [URL] {
        let binary = URL(fileURLWithPath: executable)
        let dir = binary.deletingLastPathComponent()
        var directories = [
            dir,
            dir.appendingPathComponent("../Resources", isDirectory: true),
            dir.appendingPathComponent("../../Resources", isDirectory: true),
        ]
        directories.append(home.appendingPathComponent("Library/Application Support/RetroArch", isDirectory: true))
        return directories.map { $0.standardizedFileURL }
    }

    /// Database for a playlist's `db_name` ("Sony - PlayStation 2").
    func database(named dbName: String) -> RetroArchDatabase? {
        let base = (dbName as NSString).deletingPathExtension
        guard !base.isEmpty else { return nil }
        if let cached = databases[base] {
            return cached
        }
        for directory in Self.standardDirectories(executable: executable, home: home) {
            let url = directory.appendingPathComponent("database/rdb/\(base).rdb")
            guard let data = try? fs.readData(from: url),
                  let text = String(data: data, encoding: .utf8) else { continue }
            let database = RetroArchDatabase.parse(text)
            if !database.entries.isEmpty {
                databases[base] = database
                return database
            }
        }
        return nil
    }
}
