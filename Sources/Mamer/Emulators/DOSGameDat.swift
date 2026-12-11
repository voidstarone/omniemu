import Foundation

/// How libretro's DOS dat keys a file: its name, size and CRC-32. A zip's
/// central directory carries all three, so an archive is identified
/// without unpacking it.
struct DOSFileKey: Codable, Hashable, Sendable {
    /// Upper-cased: DOS names are case-insensitive, archives spell them
    /// either way.
    let name: String
    let size: UInt64
    let crc32: UInt32

    init(name: String, size: UInt64, crc32: UInt32) {
        self.name = name.uppercased()
        self.size = size
        self.crc32 = crc32
    }
}

/// One release the dat lists, with the files that identify it.
struct DOSDatGame: Codable, Equatable, Sendable {
    /// libretro's name ("Elder Scrolls, The: Arena"), which is also the
    /// libretro-thumbnails image name.
    var title: String
    var year: String?
    var developer: String?
    var genre: String?
    var files: [DOSFileKey]
}

/// libretro's DOS dat as a lookup table: file key to release.
struct DOSGameIndex: Codable, Sendable {
    let games: [DOSDatGame]
    /// Every release keyed by each file, first listed first.
    private let gamesByFile: [DOSFileKey: [Int]]

    private enum CodingKeys: String, CodingKey {
        case games
    }

    init(games: [DOSDatGame]) {
        self.games = games
        var gamesByFile: [DOSFileKey: [Int]] = [:]
        for (index, game) in games.enumerated() {
            for file in game.files {
                gamesByFile[file, default: []].append(index)
            }
        }
        self.gamesByFile = gamesByFile
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(games: try container.decode([DOSDatGame].self, forKey: .games))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(games, forKey: .games)
    }

    var isEmpty: Bool { games.isEmpty }

    func game(for key: DOSFileKey) -> DOSDatGame? {
        gamesByFile[key]?.first.map { games[$0] }
    }

    /// Indexes into `games` of every release that lists the file.
    func gameIndexes(for key: DOSFileKey) -> [Int] {
        gamesByFile[key] ?? []
    }
}

/// Reads clrmamepro dat text (libretro-database's dat/DOS.dat):
///
///     game (
///         name "Abuse"
///         genre "Action"
///         releaseyear "1995"
///         developer "Crack dot Com"
///         rom ( name "ABUSE.EXE" size 1234 crc 0A1B2C3D )
///     )
enum DOSDatParser {
    /// The file kinds the dat keys games by (its header's `extensions`).
    static let fileExtensions: Set<String> = ["bat", "com", "exe", "ima", "img"]

    static func parse(_ text: String) -> DOSGameIndex {
        var games: [DOSDatGame] = []
        var current: DOSDatGame?
        func finish() {
            if let game = current, !game.title.isEmpty, !game.files.isEmpty {
                games.append(game)
            }
            current = nil
        }
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "game (" || line.hasPrefix("game (") {
                finish()
                current = DOSDatGame(title: "", files: [])
                continue
            }
            guard current != nil else { continue }
            if line == ")" {
                finish()
            } else if line.hasPrefix("rom (") {
                if let file = rom(line) { current?.files.append(file) }
            } else if let (field, value) = field(line), !value.isEmpty {
                switch field {
                case "name": current?.title = value
                case "releaseyear": current?.year = value
                case "developer": current?.developer = value
                case "genre": current?.genre = value
                default: break
                }
            }
        }
        finish()
        return DOSGameIndex(games: games)
    }

    /// `name "Abuse"` -> ("name", "Abuse").
    private static func field(_ line: String) -> (String, String)? {
        guard let space = line.firstIndex(of: " ") else { return nil }
        let value = line[line.index(after: space)...].trimmingCharacters(in: .whitespaces)
        guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return nil }
        return (String(line[..<space]), String(value.dropFirst().dropLast()))
    }

    /// `rom ( name "GAME.EXE" size 1234 crc 0A1B2C3D )`; the name may hold
    /// spaces, so it is read between its quotes.
    private static func rom(_ line: String) -> DOSFileKey? {
        guard let open = line.range(of: "name \""),
              let close = line[open.upperBound...].firstIndex(of: "\"") else { return nil }
        let name = String(line[open.upperBound ..< close])
        let words = line[line.index(after: close)...].split(separator: " ")
        func value(after key: String) -> Substring? {
            words.firstIndex(of: Substring(key)).flatMap { words.index(after: $0) < words.endIndex ? words[words.index(after: $0)] : nil }
        }
        guard !name.isEmpty,
              let size = value(after: "size").flatMap({ UInt64($0) }),
              let crc = value(after: "crc").flatMap({ UInt32($0, radix: 16) }) else { return nil }
        return DOSFileKey(name: name, size: size, crc32: crc)
    }
}
