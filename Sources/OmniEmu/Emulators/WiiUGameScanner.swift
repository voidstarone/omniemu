import Foundation

/// A Wii U title that is a folder: either its files, or the encrypted
/// contents as Nintendo's servers have them.
struct WiiUTitleFolder: Equatable, Sendable {
    /// What an emulator is told to open.
    let program: URL
    /// Whether it starts by itself; updates and add-ons do not.
    let isGame: Bool
    /// As the console's menu shows it.
    let title: String?

    /// The folders in one that is not encrypted.
    static let parts = ["code", "content", "meta"]
    /// Says what is in an encrypted one.
    static let contentsList = "title.tmd"

    /// Nil for any other folder. Blocks on disk I/O.
    init?(at folder: URL, fs: FileReading) {
        func item(_ path: String, isDirectory: Bool = false) -> URL { folder.appendingPathComponent(path, isDirectory: isDirectory) }
        if Self.parts.allSatisfy({ fs.fileExists(atPath: item($0, isDirectory: true).path) }) {
            let facts = (try? fs.readData(from: item("meta/meta.xml"))).map(XMLElementTexts.init)
            let id = facts?.texts(at: "title_id").first.flatMap { UInt64($0, radix: 16) }
            program = folder
            // One that cannot be read now stays in the library.
            isGame = id.map(Self.isGame) ?? true
            title = facts.flatMap(Self.title)
            return
        }
        let list = item(Self.contentsList)
        guard fs.fileExists(atPath: list.path), let data = try? fs.readData(from: list),
              let id = Self.titleID(inContentsList: data), Self.isWiiU(id) else { return nil }
        program = list
        isGame = Self.isGame(id)
        title = nil
    }

    private static func title(in facts: XMLElementTexts) -> String? {
        // Every language has its own; not every one is filled in.
        (facts.texts(at: "longname_en") + facts.texts(startingWith: "longname_"))
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .first { !$0.isEmpty }
    }

    // MARK: - Title ids

    /// The Wii's downloads have such a list too.
    private static func isWiiU(_ id: UInt64) -> Bool { id >> 48 == 0x0005 }

    /// Games, demos and homebrew; the rest are updates, add-ons and parts
    /// of the system.
    private static func isGame(_ id: UInt64) -> Bool {
        isWiiU(id) && [0x00, 0x02, 0x0F].contains(id >> 32 & 0xFF)
    }

    /// Behind the signature, its issuer and the versions.
    private static func titleID(inContentsList data: Data) -> UInt64? {
        let bytes = data.dropFirst(0x18C).prefix(8)
        return bytes.count == 8 ? bytes.reduce(0) { $0 << 8 | UInt64($1) } : nil
    }
}

/// Wii U games as disc images, archives and homebrew, and as folders.
struct WiiUGameScannerImpl: ConsoleGameScanning {
    static let fileExtensions: Set<String> = ["wua", "wud", "wux", "wuhb", "rpx"]

    /// Who scans, for the log.
    let label: String
    let mediaScanner: MediaScanning
    let fs: FileSystem

    func games(in directories: [MediaDirectoryConfig], isWanted: (ScannedMedia) -> Bool) -> [ConsoleGame] {
        let fs = fs
        // Titles hold thousands of files; never look for games inside one.
        let subfolders = SubfolderScan(depth: SubfolderScan.unpackedArchiveDepth) { WiiUTitleFolder(at: $0, fs: fs) != nil }
        let files = mediaScanner.scan(
            directories: directories, extensions: Self.fileExtensions, label: label, directoryKind: "media", subfolders: subfolders
        )
        let folders = mediaScanner.scanFolders(
            directories: directories, label: label, subfolders: subfolders, isGame: { WiiUTitleFolder(at: $0, fs: fs) != nil }
        )
        return files.filter(isWanted).map { Self.game($0, title: nil) } + folders.compactMap { media in
            guard let folder = WiiUTitleFolder(at: media.url, fs: fs), folder.isGame else { return nil }
            return Self.game(media, title: folder.title)
        }
    }

    private static func game(_ media: ScannedMedia, title: String?) -> ConsoleGame {
        ConsoleGame(media: media, title: title ?? DiscNaming.prettify(removingIDs(from: media.name)), serial: nil)
    }

    /// Dumps are often named "Game [AMKE01]" or "Game [000500001010EC00]".
    private static func removingIDs(from name: String) -> String {
        let bare = name.replacing(/\s*\[(?:[0-9A-Fa-f]{16}|[A-Z0-9]{4}[0-9]{2})\]/, with: "")
        return bare.isEmpty ? name : bare
    }
}
