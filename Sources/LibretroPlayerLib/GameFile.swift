import FileAccess
import Foundation

/// The file handed to a core: the game itself, the one unpacked from a zip,
/// or a command that starts an arcade set. What is made for it is kept until
/// `discard` or as long as this object lives.
final class GameFile {
    typealias Disk = FileSystem & FileDescribing & TemporaryDirectoryProviding & SymbolicLinking

    let url: URL
    private let disk: Disk
    private let scratch: URL?

    /// `extensions` are those the core reads. A core that reads zips itself
    /// gets the archive.
    init(game: URL, extensions: Set<String>, disk: Disk, unpacker: GameArchiveUnpacking) throws {
        self.disk = disk
        guard game.pathExtension.lowercased() == "zip", !extensions.contains("zip") else {
            // Fails here, with the system's reason, when it is missing.
            _ = try disk.describe(game)
            url = game
            scratch = nil
            return
        }
        (url, scratch) = try Self.inScratchFolder(on: disk) {
            try Self.unpack(game, extensions: extensions, into: $0, disk: disk, unpacker: unpacker)
        }
    }

    /// Starts `set`, whose own file is `game`.
    init(set: ArcadeSet, game: URL, saves: URL, hidesCrosshairs: Bool, disk: Disk) throws {
        self.disk = disk
        (url, scratch) = try Self.inScratchFolder(on: disk) {
            try ArcadeLaunchFiles(disk: disk).write(
                starting: set, of: game, saves: saves, hidesCrosshairs: hidesCrosshairs, to: $0
            )
        }
    }

    private static func inScratchFolder(on disk: Disk, make: (URL) throws -> URL) throws -> (file: URL, folder: URL?) {
        let folder = disk.temporaryDirectory
            .appendingPathComponent("MamerPlayer-\(UUID().uuidString)", isDirectory: true)
        do {
            try disk.createDirectory(at: folder, withIntermediateDirectories: true)
            return (try make(folder), folder)
        } catch {
            try? disk.removeItem(at: folder)
            throw error
        }
    }

    deinit { discard() }

    /// Deletes what was made for the launch; the game itself is never touched. Called
    /// when the game ends, because a process that exits runs no deinits.
    func discard() {
        if let scratch { try? disk.removeItem(at: scratch) }
    }

    private static func unpack(
        _ archive: URL, extensions: Set<String>, into folder: URL, disk: Disk, unpacker: GameArchiveUnpacking
    ) throws -> URL {
        _ = try disk.describe(archive)
        guard try unpacker.unpack(archive, extensions: extensions, into: folder) else {
            throw LibretroError.damagedArchive(archive.lastPathComponent)
        }
        // The game is the largest match; a README.md is not a Mega Drive game.
        guard let game = try disk.describeContents(of: folder).max(by: { $0.size < $1.size }) else {
            throw LibretroError.noGameInArchive(archive.lastPathComponent)
        }
        return game.url
    }
}
