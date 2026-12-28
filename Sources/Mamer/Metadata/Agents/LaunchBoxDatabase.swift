import Foundation

/// Facts about games on every platform Mamer knows, from LaunchBox's games
/// database (Metadata.zip, about 110 MB). Matched by platform and title,
/// since the database has no disc serials. Downloaded once a month and
/// reduced to the platforms Mamer covers.
protocol LaunchBoxLookup: Sendable {
    /// The first of `titles` the database knows on the console.
    func metadata(consoleKey: String, titles: [String]) async -> AgentLookup<GameMetadata>
}

/// What the index keeps of one game.
struct LaunchBoxEntry: Codable, Equatable, Sendable {
    var metadata = GameMetadata()
    var boxes: [BoxScanFiles] = []

    private enum CodingKeys: String, CodingKey {
        case boxes
    }

    init(metadata: GameMetadata = GameMetadata(), boxes: [BoxScanFiles] = []) {
        self.metadata = metadata
        self.boxes = boxes
    }

    /// The facts lie beside the boxes, so an index written before there were
    /// any still answers until it is rebuilt.
    init(from decoder: Decoder) throws {
        metadata = try GameMetadata(from: decoder)
        boxes = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([BoxScanFiles].self, forKey: .boxes) ?? []
    }

    func encode(to encoder: Encoder) throws {
        try metadata.encode(to: encoder)
        guard !boxes.isEmpty else { return }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(boxes, forKey: .boxes)
    }
}

struct LaunchBoxDatabase: LaunchBoxLookup, BoxScanLookup {
    static let url = URL(string: "https://gamesdb.launchbox-app.com/Metadata.zip")!
    static let member = "Metadata.xml"

    private let index: DownloadedIndex<[String: LaunchBoxEntry]>

    init(cacheDirectory: URL, downloader: FileDownloading, extractor: ZipExtracting, fs: FileSystem) {
        let download = ZippedDatabaseDownload(
            url: Self.url,
            member: Self.member,
            files: fs,
            downloader: downloader,
            extractor: extractor,
            scratchDirectory: cacheDirectory.appendingPathComponent("downloads", isDirectory: true)
        )
        index = DownloadedIndex(
            label: "LaunchBox",
            cacheFile: cacheDirectory.appendingPathComponent("launchbox-index.json"),
            maxAge: 30 * 24 * 3600,
            coverage: LaunchBoxPlatforms.byConsoleKey.values.sorted().joined(separator: ",") + "|boxes",
            fs: fs,
            build: {
                try await download.withExtractedFile { file in
                    NSLog("Metadata: indexing the LaunchBox games database")
                    let entries = try LaunchBoxXMLParser.parse(contentsOf: file)
                    guard !entries.isEmpty else { throw DownloadedIndexError.parse("no games in \(Self.member)") }
                    return entries
                }
            }
        )
    }

    func metadata(consoleKey: String, titles: [String]) async -> AgentLookup<GameMetadata> {
        await lookUp(consoleKey: consoleKey, titles: titles) { $0.metadata.isEmpty ? nil : $0.metadata }
    }

    func boxScans(consoleKey: String, titles: [String]) async -> AgentLookup<[BoxScanFiles]> {
        await lookUp(consoleKey: consoleKey, titles: titles) { $0.boxes.isEmpty ? nil : $0.boxes }
    }

    private func lookUp<Value: Sendable>(
        consoleKey: String, titles: [String], _ value: (LaunchBoxEntry) -> Value?
    ) async -> AgentLookup<Value> {
        guard let entries = await index.index() else { return .failed("LaunchBox database unavailable") }
        for title in titles {
            if let entry = entries[LaunchBoxXMLParser.key(consoleKey: consoleKey, title: title)], let found = value(entry) {
                return .found(found)
            }
        }
        return .notFound
    }
}

/// LaunchBox's platform names for Mamer's console keys.
enum LaunchBoxPlatforms {
    static let byConsoleKey: [String: String] = [
        "arcade": "Arcade",
        "psx": "Sony Playstation",
        "ps2": "Sony Playstation 2",
        "ps3": "Sony Playstation 3",
        "snes": "Super Nintendo Entertainment System",
        "nes": "Nintendo Entertainment System",
        "gb": "Nintendo Game Boy",
        "gbc": "Nintendo Game Boy Color",
        "gba": "Nintendo Game Boy Advance",
        "n64": "Nintendo 64",
        "genesis": "Sega Genesis",
        "sms": "Sega Master System",
        "gamegear": "Sega Game Gear",
        "sg1000": "Sega SG-1000",
        "segacd": "Sega CD",
        "saturn": "Sega Saturn",
        "dreamcast": "Sega Dreamcast",
        "psp": "Sony PSP",
        "pce": "NEC TurboGrafx-16",
        "pcenginecd": "NEC TurboGrafx-CD",
        "a2600": "Atari 2600",
        "a5200": "Atari 5200",
        "a7800": "Atari 7800",
        "lynx": "Atari Lynx",
        "neogeo": "SNK Neo Geo AES",
        "ngp": "SNK Neo Geo Pocket",
        "ngpc": "SNK Neo Geo Pocket Color",
        "dos": "MS-DOS",
        "gamecube": "Nintendo GameCube",
        "wii": "Nintendo Wii",
    ]

    static let consoleKeyByPlatform: [String: String] = Dictionary(
        byConsoleKey.map { ($0.value, $0.key) },
        uniquingKeysWith: { first, _ in first }
    )
}

/// Reads LaunchBox's Metadata.xml as a stream: each `<Game>` on a platform
/// Mamer covers, under its name and every `<GameAlternateName>` given for
/// it, with the `<GameImage>` entries of its box. The first game listed
/// under a name keeps it.
final class LaunchBoxXMLParser: NSObject, XMLParserDelegate {
    static let summaryLimit = 800

    private struct Game {
        var name = ""
        var platform = ""
        var databaseID = ""
        var metadata = GameMetadata()
    }

    /// A game on a platform Mamer covers, and its scans by region.
    private struct Known {
        let consoleKey: String
        let metadata: GameMetadata
        var backs: [(region: String, file: String)] = []
        var spines: [(region: String, file: String)] = []

        /// The releases with both scans, else one of whatever there is.
        var boxes: [BoxScanFiles] {
            let whole = backs.compactMap { back in
                spines.first { $0.region == back.region }.map {
                    BoxScanFiles(region: back.region, back: back.file, spine: $0.file)
                }
            }
            guard whole.isEmpty, !(backs.isEmpty && spines.isEmpty) else { return whole }
            return [BoxScanFiles(region: "", back: backs.first?.file, spine: spines.first?.file)]
        }
    }

    /// By database id, for the names and images listed after all the games.
    private var byDatabaseID: [String: Known] = [:]
    /// Lookup key -> database id.
    private var names: [String: String] = [:]
    private var image: [String: String]?
    private var game: Game?
    private var alternate: (name: String, databaseID: String)?
    private var text = ""

    static func key(consoleKey: String, title: String) -> String {
        "\(consoleKey)|\(MetadataTitleKey.make(title))"
    }

    static func parse(contentsOf file: URL) throws -> [String: LaunchBoxEntry] {
        guard let stream = InputStream(url: file) else {
            throw DownloadedIndexError.parse("cannot open \(file.lastPathComponent)")
        }
        return try parse(XMLParser(stream: stream))
    }

    static func parse(data: Data) throws -> [String: LaunchBoxEntry] {
        try parse(XMLParser(data: data))
    }

    private static func parse(_ parser: XMLParser) throws -> [String: LaunchBoxEntry] {
        let delegate = LaunchBoxXMLParser()
        parser.delegate = delegate
        guard parser.parse() else {
            throw DownloadedIndexError.parse(parser.parserError?.localizedDescription ?? "invalid XML")
        }
        let entries = delegate.byDatabaseID.mapValues { LaunchBoxEntry(metadata: $0.metadata, boxes: $0.boxes) }
        return delegate.names.compactMapValues { entries[$0] }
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
        case "Game": game = Game()
        case "GameAlternateName": alternate = ("", "")
        case "GameImage": image = [:]
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if game != nil || alternate != nil || image != nil { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        if game != nil {
            endGameField(element, value: value)
        } else if alternate != nil {
            endAlternateField(element, value: value)
        } else if image != nil {
            endImageField(element, value: value)
        }
    }

    private func endGameField(_ element: String, value: String) {
        let present = value.isEmpty ? nil : value
        switch element {
        case "Name": game?.name = value
        case "Platform": game?.platform = value
        case "DatabaseID": game?.databaseID = value
        case "Publisher": game?.metadata.publisher = present
        case "Genres": game?.metadata.genre = Self.displayGenre(value)
        case "Overview": game?.metadata.summary = present.map { String($0.prefix(Self.summaryLimit)) }
        case "MaxPlayers": game?.metadata.players = Int(value).flatMap { $0 > 0 ? $0 : nil }
        case "ReleaseYear":
            if game?.metadata.year == nil { game?.metadata.year = present }
        case "ReleaseDate":
            // "1997-10-15"; the year is all the library shows.
            if value.count >= 4 { game?.metadata.year = String(value.prefix(4)) }
        case "Game":
            if let game { finish(game) }
            game = nil
        default:
            break
        }
    }

    private func endAlternateField(_ element: String, value: String) {
        switch element {
        case "AlternateName": alternate?.name = value
        case "DatabaseID": alternate?.databaseID = value
        case "GameAlternateName":
            if let alternate, let known = byDatabaseID[alternate.databaseID], !alternate.name.isEmpty {
                add(alternate.databaseID, consoleKey: known.consoleKey, title: alternate.name)
            }
            alternate = nil
        default:
            break
        }
    }

    private func endImageField(_ element: String, value: String) {
        guard element == "GameImage" else {
            image?[element] = value
            return
        }
        defer { image = nil }
        guard let image, let id = image["DatabaseID"], byDatabaseID[id] != nil, let file = image["FileName"] else { return }
        let scan = (region: image["Region"] ?? "", file: file)
        switch image["Type"] {
        case "Box - Back": byDatabaseID[id]?.backs.append(scan)
        case "Box - Spine": byDatabaseID[id]?.spines.append(scan)
        default: break
        }
    }

    private func finish(_ game: Game) {
        guard let consoleKey = LaunchBoxPlatforms.consoleKeyByPlatform[game.platform],
              !game.name.isEmpty else { return }
        let id = game.databaseID.isEmpty ? "unnumbered \(byDatabaseID.count)" : game.databaseID
        byDatabaseID[id] = Known(consoleKey: consoleKey, metadata: game.metadata)
        add(id, consoleKey: consoleKey, title: game.name)
    }

    private func add(_ id: String, consoleKey: String, title: String) {
        let key = Self.key(consoleKey: consoleKey, title: title)
        if names[key] == nil {
            names[key] = id
        }
    }

    /// "Action; Shooter" -> "Action, Shooter".
    static func displayGenre(_ raw: String) -> String? {
        let parts = raw.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
