import Foundation

/// Facts about games on every platform OmniEmu knows, from LaunchBox's games
/// database (Metadata.zip, about 110 MB). Matched by platform and title,
/// since the database has no disc serials. Downloaded once a month and
/// reduced to the platforms OmniEmu covers.
protocol LaunchBoxLookup: Sendable {
    /// The first of `titles` the database knows on the console.
    func metadata(consoleKey: String, titles: [String]) async -> AgentLookup<GameMetadata>
    /// The images of the first of `titles` that has any on the console.
    func pictures(consoleKey: String, titles: [String]) async -> AgentLookup<[LaunchBoxPicture]>
}

/// What the index keeps of one game.
struct LaunchBoxEntry: Codable, Equatable, Sendable {
    var metadata = GameMetadata()
    var pictures: [LaunchBoxPicture] = []

    /// The scans of every release's box, in the order they are listed.
    var boxes: [BoxScanFiles] {
        var releases: [BoxScanFiles] = []
        for picture in pictures {
            guard let side = Self.sides[picture.kind] else { continue }
            let index = releases.firstIndex { $0.region == picture.region } ?? releases.endIndex
            if index == releases.endIndex { releases.append(BoxScanFiles(region: picture.region)) }
            releases[index][keyPath: side] = releases[index][keyPath: side] ?? picture.file
        }
        return releases
    }

    private static var sides: [ArtworkKind: WritableKeyPath<BoxScanFiles, String?>] {
        [.boxart: \.front, .boxBack: \.back, .boxSpine: \.spine]
    }

    private enum CodingKeys: String, CodingKey {
        case pictures
    }

    init(metadata: GameMetadata = GameMetadata(), pictures: [LaunchBoxPicture] = []) {
        self.metadata = metadata
        self.pictures = pictures
    }

    /// The facts lie beside the images, so an index written before there were
    /// any still answers until it is rebuilt.
    init(from decoder: Decoder) throws {
        metadata = try GameMetadata(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pictures = try container.decodeIfPresent([LaunchBoxPicture].self, forKey: .pictures) ?? []
    }

    func encode(to encoder: Encoder) throws {
        try metadata.encode(to: encoder)
        guard !pictures.isEmpty else { return }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(pictures, forKey: .pictures)
    }
}

struct LaunchBoxDatabase: LaunchBoxLookup, BoxScanLookup {
    static let url = URL(string: "https://gamesdb.launchbox-app.com/Metadata.zip")!
    static let member = "Metadata.xml"

    private let index: DownloadedIndex<LaunchBoxIndex>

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
            label: "LaunchBox",
            cacheFile: cacheDirectory.appendingPathComponent("launchbox-index.json"),
            maxAge: 30 * 24 * 3600,
            coverage: LaunchBoxPlatforms.byConsoleKey.values.sorted().joined(separator: ",") + "|pictures",
            fs: fs,
            now: now,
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
        await lookUp(consoleKey: consoleKey, titles: titles) { entry in
            let boxes = entry.boxes
            return boxes.contains { $0.back != nil || $0.spine != nil } ? boxes : nil
        }
    }

    func pictures(consoleKey: String, titles: [String]) async -> AgentLookup<[LaunchBoxPicture]> {
        await lookUp(consoleKey: consoleKey, titles: titles) { $0.pictures.isEmpty ? nil : $0.pictures }
    }

    private func lookUp<Value: Sendable>(
        consoleKey: String, titles: [String], _ value: (LaunchBoxEntry) -> Value?
    ) async -> AgentLookup<Value> {
        guard let entries = await index.index() else { return .failed("LaunchBox database unavailable") }
        for title in titles {
            if let entry = entries[consoleKey: consoleKey, title: title], let found = value(entry) {
                return .found(found)
            }
        }
        return .notFound
    }
}

extension LaunchBoxDatabase: MemoryCache {
    func emptyMemory() async { await index.emptyMemory() }
}

/// LaunchBox's platform names for OmniEmu's console keys.
enum LaunchBoxPlatforms {
    static let byConsoleKey: [String: String] = [
        "arcade": "Arcade",
        "psx": "Sony Playstation",
        "ps2": "Sony Playstation 2",
        "ps3": "Sony Playstation 3",
        "ps4": "Sony Playstation 4",
        "snes": "Super Nintendo Entertainment System",
        "nes": "Nintendo Entertainment System",
        "gb": "Nintendo Game Boy",
        "gbc": "Nintendo Game Boy Color",
        "gba": "Nintendo Game Boy Advance",
        "nds": "Nintendo DS",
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
        "xbox": "Microsoft Xbox",
        "xbox360": "Microsoft Xbox 360",
        "gamecube": "Nintendo GameCube",
        "wii": "Nintendo Wii",
        "wiiu": "Nintendo Wii U",
    ]

    static let consoleKeyByPlatform: [String: String] = Dictionary(
        byConsoleKey.map { ($0.value, $0.key) },
        uniquingKeysWith: { first, _ in first }
    )
}

/// Reads LaunchBox's Metadata.xml as a stream: each `<Game>` on a platform
/// OmniEmu covers, under its name and every `<GameAlternateName>` given for
/// it, with the `<GameImage>` entries of use here. The first game listed
/// under a name keeps it.
final class LaunchBoxXMLParser: NSObject, XMLParserDelegate {
    static let summaryLimit = 800

    private struct Game {
        var name = ""
        var platform = ""
        var databaseID = ""
        var metadata = GameMetadata()
    }

    /// A game on a platform OmniEmu covers, and its images.
    private struct Known {
        let consoleKey: String
        let metadata: GameMetadata
        var selection = LaunchBoxPictureSelection()
    }

    /// By database id, for the names and images listed after all the games.
    private var byDatabaseID: [String: Known] = [:]
    /// Lookup key -> database id.
    private var names: [String: String] = [:]
    private var image: [String: String]?
    private var game: Game?
    private var alternate: (name: String, databaseID: String)?
    private var text = ""

    static func parse(contentsOf file: URL) throws -> LaunchBoxIndex {
        guard let stream = InputStream(url: file) else {
            throw DownloadedIndexError.parse("cannot open \(file.lastPathComponent)")
        }
        return try parse(XMLParser(stream: stream))
    }

    static func parse(data: Data) throws -> LaunchBoxIndex {
        try parse(XMLParser(data: data))
    }

    private static func parse(_ parser: XMLParser) throws -> LaunchBoxIndex {
        let delegate = LaunchBoxXMLParser()
        parser.delegate = delegate
        guard parser.parse() else {
            throw DownloadedIndexError.parse(parser.parserError?.localizedDescription ?? "invalid XML")
        }
        return LaunchBoxIndex(
            names: delegate.names,
            entries: delegate.byDatabaseID.mapValues {
                LaunchBoxEntry(metadata: $0.metadata, pictures: $0.selection.pictures)
            }
        )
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
        byDatabaseID[id]?.selection.add(type: image["Type"] ?? "", region: image["Region"] ?? "", file: file)
    }

    private func finish(_ game: Game) {
        guard let consoleKey = LaunchBoxPlatforms.consoleKeyByPlatform[game.platform],
              !game.name.isEmpty else { return }
        let id = game.databaseID.isEmpty ? "unnumbered \(byDatabaseID.count)" : game.databaseID
        byDatabaseID[id] = Known(consoleKey: consoleKey, metadata: game.metadata)
        add(id, consoleKey: consoleKey, title: game.name)
    }

    private func add(_ id: String, consoleKey: String, title: String) {
        let key = LaunchBoxIndex.key(consoleKey: consoleKey, title: title)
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
