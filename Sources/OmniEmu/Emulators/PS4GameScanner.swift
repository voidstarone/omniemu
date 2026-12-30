import Foundation

/// PlayStation 4 games as folders, the way their packages unpack: eboot.bin
/// beside sce_sys. Updates and add-ons look much the same and are left out;
/// an update is used when it lies beside its game as "<title id>-UPDATE".
struct PS4GameScannerImpl: ConsoleGameScanning {
    static let console = ConsoleCatalog.Console(key: "ps4", title: "PlayStation 4")

    private static let settingsPath = "sce_sys/param.sfo"
    /// PARAM.SFO's category of an update and of add-on content.
    private static let extraCategories: Set<String> = ["gp", "ac"]

    /// Who scans, for the log.
    let label: String
    let mediaScanner: MediaScanning
    let fs: FileSystem

    func games(in directories: [MediaDirectoryConfig], isWanted: (ScannedMedia) -> Bool) -> [ConsoleGame] {
        let fs = fs
        // Titles hold thousands of files; never look for games inside one.
        let subfolders = SubfolderScan(depth: SubfolderScan.unpackedArchiveDepth) { Self.isTitleFolder($0, fs: fs) }
        return mediaScanner.scanFolders(
            directories: directories, label: label, subfolders: subfolders,
            isGame: { Self.isGameFolder($0, fs: fs) }
        ).compactMap(game)
    }

    /// Whether a folder holds a game that starts, or an update with a
    /// program of its own.
    static func isGameFolder(_ url: URL, fs: FileSystem) -> Bool {
        isTitleFolder(url, fs: fs) && fs.fileExists(atPath: url.appendingPathComponent("eboot.bin").path)
    }

    /// Any PlayStation 4 title: a game, an update or add-on content.
    static func isTitleFolder(_ url: URL, fs: FileSystem) -> Bool {
        fs.fileExists(atPath: url.appendingPathComponent(settingsPath).path)
    }

    private func game(_ media: ScannedMedia) -> ConsoleGame? {
        let sfo = (try? fs.readData(from: media.url.appendingPathComponent(Self.settingsPath))).flatMap(ParamSFOReader.read)
        if let category = sfo?.category, Self.extraCategories.contains(category) { return nil }
        let serial = sfo?.titleID.flatMap(DiscSerial.fromBare) ?? DiscSerial.fromBare(media.name)
        return ConsoleGame(
            media: media, title: sfo?.displayTitle ?? serial ?? DiscNaming.prettify(media.name), serial: serial
        )
    }
}
