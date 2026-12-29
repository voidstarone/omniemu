import FileAccess
import Foundation

/// An arcade game as MAME starts it: a set of ROM chips it finds by name,
/// with the sets that one needs (its parent, BIOS, devices and hard disk
/// images), in the folders it is told to search.
public struct ArcadeSet: Equatable, Sendable {
    public var name: String
    /// Searched in this order, after the game's own folder. Only read.
    public var folders: [URL]

    public init(name: String, folders: [URL] = []) {
        self.name = name
        self.folders = folders
    }

    /// Set names are command line words, so nothing else may pass for one.
    var isValid: Bool {
        !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }
}

/// The files MAME's core reads at the start, made for one launch: a command
/// naming the set, and the settings that keep whatever MAME writes in the
/// player's own folders. The command itself has no room for long paths.
struct ArcadeLaunchFiles {
    typealias Disk = FileSystem & FileDescribing & TemporaryDirectoryProviding & SymbolicLinking

    /// One clear pixel. Players see where their real guns point.
    static let noCrosshair = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII="
    ) ?? Data()
    private static let crosshairs = 1...8

    let disk: Disk

    /// Writes them to `folder`, an empty one, and returns the command.
    func write(starting set: ArcadeSet, of game: URL, saves: URL, hidesCrosshairs: Bool, to folder: URL) throws -> URL {
        guard set.isValid else { throw LibretroError.incompleteSet(set.name) }
        // Fails here, with the system's reason, when it is missing.
        _ = try disk.describe(game)
        try linkMisnamed(game, as: set.name, in: folder)
        if hidesCrosshairs {
            for number in Self.crosshairs {
                try disk.writeData(Self.noCrosshair, to: file("cross\(number).png", in: folder), options: [])
            }
        }
        try write(settings(set: set, game: game, saves: saves, folder: folder), to: file("mame.ini", in: folder))
        return try command(set.name, in: folder)
    }

    /// A command for MAME that reads its settings from `folder` alone, not
    /// from those of a MAME the user installed.
    func command(_ words: String, in folder: URL) throws -> URL {
        let command = file("launch.cmd", in: folder)
        try write("\(words) -inipath \"\(folder.path)\"", to: command)
        return command
    }

    private func settings(set: ArcadeSet, game: URL, saves: URL, folder: URL) -> String {
        var seen = Set<String>()
        let roms = ([folder, game.deletingLastPathComponent()] + set.folders).map(\.path).filter { seen.insert($0).inserted }
        let written = ["cfg", "nvram", "input", "state", "snapshot", "diff", "comment", "share"].map {
            ("\($0)_directory", saves.appendingPathComponent($0, isDirectory: true).path)
        }
        return ([("rompath", roms.joined(separator: ";")), ("crosshairpath", folder.path)] + written)
            .map { "\($0) \"\($1)\"\n" }.joined()
    }

    /// "hotd(1).zip" is a download of "hotd": MAME goes by the name, also
    /// for the folder with the game's hard disk images.
    private func linkMisnamed(_ game: URL, as name: String, in folder: URL) throws {
        let base = game.deletingPathExtension()
        guard base.lastPathComponent != name else { return }
        try disk.createSymbolicLink(at: file("\(name).\(game.pathExtension)", in: folder), withDestinationURL: game)
        let images = game.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent, isDirectory: true)
        guard disk.isDirectory(atPath: images.path) else { return }
        try disk.createSymbolicLink(at: folder.appendingPathComponent(name, isDirectory: true), withDestinationURL: images)
    }

    private func file(_ name: String, in folder: URL) -> URL { folder.appendingPathComponent(name, isDirectory: false) }

    private func write(_ text: String, to file: URL) throws {
        try disk.writeData(Data(text.utf8), to: file, options: [])
    }
}
