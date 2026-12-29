import Foundation

/// Finds one console's games where file types alone do not tell them. Not
/// tied to an actor: it blocks on disk I/O and is called off the main actor.
protocol ConsoleGameScanning: Sendable {
    /// - Parameter isWanted: whether a disc image may be the console's.
    func games(in directories: [MediaDirectoryConfig], isWanted: @escaping @Sendable (ScannedMedia) -> Bool) async -> [ConsoleGame]
}

/// Lists the games installed in an emulator's own storage.
protocol InstalledGameScanning: Sendable {
    func installedGames(in folder: URL) -> [ConsoleGame]
}

/// A game found on disk, whichever emulator runs it.
struct ConsoleGame: Sendable {
    let media: ScannedMedia
    let title: String
    let serial: String?
    /// The name of the game's set, for a console whose games are sets.
    var setName: String?
    var facts: GameFacts?
}

/// PlayStation 3 disc images and game folders, a few folder levels deep.
/// Titles come from each game's PARAM.SFO, read from inside disc images
/// too; the serial from the folder name or the SFO.
struct PS3GameScannerImpl: ConsoleGameScanning, InstalledGameScanning {
    /// How many folder levels below a media directory games are looked
    /// for: archives often unpack to "<archive>/<game> (PS3)/<dump>".
    static let scanDepth = 3

    /// A PARAM.SFO is a few kilobytes; anything larger is not one.
    private static let maxSFOSize = 64 * 1024

    /// Who scans, for the log.
    let label: String
    let mediaScanner: MediaScanning
    let discFiles: DiscFileReading
    let fs: FileSystem

    func games(in directories: [MediaDirectoryConfig], isWanted: (ScannedMedia) -> Bool) -> [ConsoleGame] {
        let fs = fs
        // Game folders hold thousands of data files; never walk into one
        // looking for disc images or further games.
        let subfolders = SubfolderScan(depth: Self.scanDepth) { Self.isGameFolder($0, fs: fs) }
        let images = mediaScanner.scan(
            directories: directories,
            extensions: ["iso"],
            label: label,
            directoryKind: "media",
            subfolders: subfolders
        )
        // Disc dumps and unpacked installs.
        let folders = mediaScanner.scanFolders(
            directories: directories,
            label: label,
            subfolders: subfolders,
            isGame: { Self.isGameFolder($0, fs: fs) }
        )
        return images.filter(isWanted).map(imageGame) + folders.map { folderGame($0, sfo: sfoData(in: $0.url)) }
    }

    /// Games installed in RPCS3's dev_hdd0/game. Only whole games (SFO
    /// category "HG") list; updates and add-on data of disc games ("GD"
    /// and data without a PARAM.SFO) share that folder but are not games.
    func installedGames(in folder: URL) -> [ConsoleGame] {
        let directory = MediaDirectoryConfig(path: folder.path)
        let entries = (try? fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return entries
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard Self.isGameFolder(url, fs: fs), let sfo = sfoData(in: url), Self.isInstalledGame(sfo) else { return nil }
                return folderGame(ScannedMedia(directory: directory, url: url), sfo: sfo)
            }
    }

    /// A folder is a game when it holds an EBOOT.BIN in one of the standard
    /// layouts: disc dumps (<dir>/PS3_GAME/USRDIR), digital installs
    /// (<dir>/USRDIR) or a bare EBOOT.BIN.
    static func isGameFolder(_ url: URL, fs: FileSystem) -> Bool {
        let layouts = [
            "PS3_GAME/USRDIR/EBOOT.BIN",
            "USRDIR/EBOOT.BIN",
            "EBOOT.BIN",
        ]
        return layouts.contains { fs.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    /// Whether an installed title is a game rather than an update or data.
    static func isInstalledGame(_ sfo: ParamSFOData) -> Bool {
        sfo.category == ParamSFOData.Category.hddGame
    }

    private func imageGame(_ media: ScannedMedia) -> ConsoleGame {
        // Disc images of PSN titles wrap a .pkg and have no PARAM.SFO.
        let sfo = discFiles.contents(ofFile: "PS3_GAME/PARAM.SFO", inImage: media.url, maxBytes: Self.maxSFOSize)
            .flatMap(ParamSFOReader.read)
        return ConsoleGame(
            media: media,
            title: Self.displayTitle(sfo: sfo) ?? DiscNaming.prettify(media.name),
            serial: sfo?.titleID.flatMap(DiscSerial.fromBare) ?? DiscSerial.fromFilename(media.name)
        )
    }

    private func folderGame(_ media: ScannedMedia, sfo: ParamSFOData?) -> ConsoleGame {
        let serial = DiscSerial.fromBare(media.name)
            ?? sfo?.titleID.flatMap(DiscSerial.fromBare)
            ?? DiscSerial.fromFilename(media.name)
        return ConsoleGame(
            media: media,
            title: Self.displayTitle(sfo: sfo) ?? serial ?? DiscNaming.prettify(media.name),
            serial: serial
        )
    }

    /// The SFO's title made presentable, or nil when it has none. SFO
    /// titles often carry trademark signs ("The Shoot™").
    private static func displayTitle(sfo: ParamSFOData?) -> String? {
        guard let title = sfo?.title?
            .replacingOccurrences(of: "™", with: "")
            .replacingOccurrences(of: "®", with: "")
            .trimmingCharacters(in: .whitespaces),
            !title.isEmpty
        else { return nil }
        return DiscNaming.prettify(title)
    }

    private func sfoData(in gameFolder: URL) -> ParamSFOData? {
        ["PS3_GAME/PARAM.SFO", "PARAM.SFO"].lazy
            .compactMap { try? fs.readData(from: gameFolder.appendingPathComponent($0)) }
            .compactMap(ParamSFOReader.read)
            .first
    }
}
