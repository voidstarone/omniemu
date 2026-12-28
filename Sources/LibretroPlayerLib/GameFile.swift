import FileAccess
import Foundation

/// The file handed to a core: the game itself, or the one unpacked from a
/// zip, which is kept until `discard` or as long as this object lives.
final class GameFile {
    typealias Disk = FileSystem & FileDescribing & TemporaryDirectoryProviding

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
        let folder = disk.temporaryDirectory
            .appendingPathComponent("MamerPlayer-\(UUID().uuidString)", isDirectory: true)
        do {
            url = try Self.unpack(game, extensions: extensions, into: folder, disk: disk, unpacker: unpacker)
        } catch {
            try? disk.removeItem(at: folder)
            throw error
        }
        scratch = folder
    }

    deinit { discard() }

    /// Deletes the unpacked copy; the game itself is never touched. Called
    /// when the game ends, because a process that exits runs no deinits.
    func discard() {
        if let scratch { try? disk.removeItem(at: scratch) }
    }

    private static func unpack(
        _ archive: URL, extensions: Set<String>, into folder: URL, disk: Disk, unpacker: GameArchiveUnpacking
    ) throws -> URL {
        _ = try disk.describe(archive)
        try disk.createDirectory(at: folder, withIntermediateDirectories: true)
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
