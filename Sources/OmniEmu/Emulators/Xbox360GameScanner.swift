import Foundation

/// Xbox 360 games as disc images, as folders with a disc's files, and as the
/// packages the console downloads.
struct Xbox360GameScannerImpl: ConsoleGameScanning {
    /// What the console starts on a disc.
    static let program = "default.xex"
    /// Packages have no file type.
    static let fileExtensions: Set<String> = ["iso", "zar", ""]

    /// Deep enough for a copy of the console's own drive:
    /// "Content/<user>/<title>/<kind>/<package>".
    private static let depth = 4
    /// The folder with the contents of a package too large for one file.
    private static let packageDataType = "data"

    /// Who scans, for the log.
    let label: String
    let mediaScanner: MediaScanning
    let discs: XboxDiscReading
    let packages: XboxPackageReading
    let fs: FileSystem

    func games(in directories: [MediaDirectoryConfig], isWanted: (ScannedMedia) -> Bool) -> [ConsoleGame] {
        let fs = fs
        // Games hold thousands of files; never look for games inside one.
        let subfolders = SubfolderScan(depth: Self.depth) {
            $0.pathExtension.lowercased() == Self.packageDataType || Self.isGameFolder($0, fs: fs)
        }
        let files = mediaScanner.scan(
            directories: directories, extensions: Self.fileExtensions, label: label, directoryKind: "media", subfolders: subfolders
        )
        let folders = mediaScanner.scanFolders(
            directories: directories, label: label, subfolders: subfolders, isGame: { Self.isGameFolder($0, fs: fs) }
        )
        return files.filter(isWanted).compactMap(game) + folders.map { Self.game($0, title: nil) }
    }

    static func isGameFolder(_ url: URL, fs: FileSystem) -> Bool {
        fs.fileExists(atPath: url.appendingPathComponent(program, isDirectory: false).path)
    }

    private func game(_ media: ScannedMedia) -> ConsoleGame? {
        switch media.url.pathExtension.lowercased() {
        case "":
            guard let package = packages.package(at: media.url), package.isGame else { return nil }
            return Self.game(media, title: package.title)
        // One that cannot be read now stays in the library.
        case "iso": return discs.generation(ofDisc: media.url) == .xbox ? nil : Self.game(media, title: nil)
        default: return Self.game(media, title: nil)
        }
    }

    private static func game(_ media: ScannedMedia, title: String?) -> ConsoleGame {
        ConsoleGame(media: media, title: title ?? DiscNaming.prettify(media.name), serial: nil)
    }
}
