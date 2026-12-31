import Clocks
import Foundation

/// GameTDB's list of every PS3 title id, disc and PSN alike, downloaded
/// once a week and kept on disk. The disc-only lists (libretro, Redump)
/// miss PSN games such as "Beyond Good & Evil HD"; this one has them.
struct GameTDBTitleList: Sendable {
    private struct CacheFile: Codable {
        let fetched: Date
        let text: String
    }

    static let url = URL(string: "https://www.gametdb.com/ps3tdb.txt?LANG=EN")!
    private static let maxAge: TimeInterval = 7 * 24 * 3600

    let http: HTTPClient
    let cacheFile: URL
    let fs: FileSystem
    var clock: DateClock

    /// The list from the disk cache while it is fresh, else GameTDB; a
    /// stale cache still answers when GameTDB does not. Empty
    /// when neither has it.
    func entries() async -> [DiscCatalogEntry] {
        let cached = readCache()
        if let cached, clock.now.timeIntervalSince(cached.fetched) < Self.maxAge {
            return Self.parse(cached.text)
        }
        if case .ok(let data) = await http.get(Self.url), let text = String(data: data, encoding: .utf8) {
            let entries = Self.parse(text)
            if !entries.isEmpty {
                writeCache(CacheFile(fetched: clock.now, text: text))
                return entries
            }
        }
        return cached.map { Self.parse($0.text) } ?? []
    }

    /// "NPUB30394 = Beyond Good & Evil HD" lines; the header line and any
    /// id that is not a title id are skipped.
    static func parse(_ text: String) -> [DiscCatalogEntry] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let separator = line.range(of: " = ") else { return nil }
            let id = String(line[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces)
            let title = String(line[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, let serial = DiscSerial.fromBare(id) else { return nil }
            return DiscCatalogEntry(serial: serial, title: title, region: region(titleID: id))
        }
    }

    /// The third letter of a PS3 title id is its region: "NPUB" is USA.
    static func region(titleID: String) -> String? {
        let regions: [Character: String] = ["U": "USA", "E": "Europe", "J": "Japan", "A": "Asia", "K": "Korea", "H": "Asia"]
        return titleID.dropFirst(2).first.flatMap { regions[$0] }
    }

    private func readCache() -> CacheFile? {
        guard let data = try? fs.readData(from: cacheFile) else { return nil }
        return try? JSONDecoder().decode(CacheFile.self, from: data)
    }

    private func writeCache(_ cache: CacheFile) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? fs.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fs.writeData(data, to: cacheFile, options: .atomic)
    }
}
