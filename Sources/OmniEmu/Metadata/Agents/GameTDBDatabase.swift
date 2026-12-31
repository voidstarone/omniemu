import Foundation

/// Facts about every PS3 title from GameTDB's database (ps3tdb.zip), by
/// title id without the dash ("BLUS30001"). Downloaded once a week.
protocol GameTDBLookup: Sendable {
    /// `.notFound` when the database has no such title, `.failed` when no
    /// copy of the database could be had.
    func metadata(titleID: String) async -> AgentLookup<GameMetadata>
}

struct GameTDBDatabase: GameTDBLookup {
    static let url = URL(string: "https://www.gametdb.com/ps3tdb.zip?LANG=EN")!
    static let member = "ps3tdb.xml"

    private let index: DownloadedIndex<[String: GameMetadata]>

    init(cacheDirectory: URL, downloader: FileDownloading, extractor: ZipExtracting, fs: FileSystem, now: @escaping @Sendable () -> Date) {
        let download = ZippedDatabaseDownload(
            url: Self.url,
            member: Self.member,
            files: fs,
            downloader: downloader,
            extractor: extractor,
            scratchDirectory: cacheDirectory.appendingPathComponent("downloads", isDirectory: true)
        )
        index = DownloadedIndex(
            label: "GameTDB",
            cacheFile: cacheDirectory.appendingPathComponent("gametdb-ps3-index.json"),
            maxAge: 7 * 24 * 3600,
            fs: fs,
            now: now,
            build: {
                try await download.withExtractedFile { file in
                    let entries = try GameTDBXMLParser.parse(contentsOf: file)
                    guard !entries.isEmpty else { throw DownloadedIndexError.parse("no games in \(Self.member)") }
                    return entries
                }
            }
        )
    }

    func metadata(titleID: String) async -> AgentLookup<GameMetadata> {
        guard let entries = await index.index() else { return .failed("GameTDB database unavailable") }
        return entries[titleID.uppercased()].map { .found($0) } ?? .notFound
    }
}

extension GameTDBDatabase: MemoryCache {
    func emptyMemory() async { await index.emptyMemory() }
}

/// Reads ps3tdb.xml: one `<game>` per title, with its id, English
/// synopsis, publisher, release year, comma-separated genres and player
/// count. The genre tree at the top of the file is skipped.
final class GameTDBXMLParser: NSObject, XMLParserDelegate {
    private var entries: [String: GameMetadata] = [:]
    private var inGame = false
    private var id = ""
    private var current = GameMetadata()
    private var localeLanguage: String?
    private var text = ""

    static func parse(contentsOf file: URL) throws -> [String: GameMetadata] {
        guard let stream = InputStream(url: file) else {
            throw DownloadedIndexError.parse("cannot open \(file.lastPathComponent)")
        }
        return try parse(XMLParser(stream: stream))
    }

    static func parse(data: Data) throws -> [String: GameMetadata] {
        try parse(XMLParser(data: data))
    }

    private static func parse(_ parser: XMLParser) throws -> [String: GameMetadata] {
        let delegate = GameTDBXMLParser()
        parser.delegate = delegate
        guard parser.parse() else {
            throw DownloadedIndexError.parse(parser.parserError?.localizedDescription ?? "invalid XML")
        }
        return delegate.entries
    }

    func parser(
        _ parser: XMLParser,
        didStartElement element: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        text = ""
        switch element {
        case "game":
            inGame = true
            id = ""
            current = GameMetadata()
        case "locale" where inGame:
            localeLanguage = attributes["lang"]
        case "date" where inGame:
            current.year = attributes["year"].flatMap { $0.isEmpty ? nil : $0 }
        case "input" where inGame:
            current.players = attributes["players"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inGame { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        guard inGame else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        switch element {
        case "id":
            id = value.uppercased()
        case "publisher":
            current.publisher = value.isEmpty ? nil : value
        case "genre":
            current.genre = Self.displayGenre(value)
        case "synopsis" where localeLanguage == "EN":
            current.summary = value.isEmpty ? nil : String(value.prefix(1200))
        case "locale":
            localeLanguage = nil
        case "game":
            inGame = false
            if !id.isEmpty, !current.isEmpty {
                entries[id] = current
            }
        default:
            break
        }
    }

    /// "racing,arcade" -> "Racing, Arcade".
    static func displayGenre(_ raw: String) -> String? {
        let parts = raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).capitalized }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
