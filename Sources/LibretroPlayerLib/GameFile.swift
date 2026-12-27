import Foundation

/// The file handed to a core: the game itself, or the one unpacked from a
/// zip, which is kept until `discard` or as long as this object lives.
final class GameFile {
    let url: URL
    private let scratch: URL?

    /// `extensions` are those the core reads. A core that reads zips itself
    /// gets the archive.
    init(game: URL, extensions: Set<String>) throws {
        guard game.pathExtension.lowercased() == "zip", !extensions.contains("zip") else {
            // Fails here, with the system's reason, when it is missing.
            _ = try game.checkResourceIsReachable()
            url = game
            scratch = nil
            return
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MamerPlayer-\(UUID().uuidString)", isDirectory: true)
        do {
            url = try Self.unpack(game, extensions: extensions, into: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        scratch = folder
    }

    deinit { discard() }

    /// Deletes the unpacked copy; the game itself is never touched. Called
    /// when the game ends, because a process that exits runs no deinits.
    func discard() {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    private static func unpack(_ archive: URL, extensions: Set<String>, into folder: URL) throws -> URL {
        _ = try archive.checkResourceIsReachable()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        // -j drops the archive's folders, so nothing lands outside `folder`.
        unzip.arguments = ["-o", "-q", "-j", "-C", archive.path]
            + extensions.sorted().map { "*.\($0)" }
            + ["-d", folder.path]
        unzip.standardInput = FileHandle.nullDevice
        unzip.standardOutput = FileHandle.nullDevice
        unzip.standardError = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        // unzip complains about every extension the archive lacks, which is
        // normal; 0, 1 (warnings) and 11 (no match) leave whole files.
        guard [0, 1, 11].contains(unzip.terminationStatus) else {
            throw LibretroError.damagedArchive(archive.lastPathComponent)
        }
        // The game is the largest match; a README.md is not a Mega Drive game.
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        let sized = try files.map { (url: $0, size: try $0.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        guard let game = sized.max(by: { $0.size < $1.size }) else {
            throw LibretroError.noGameInArchive(archive.lastPathComponent)
        }
        return game.url
    }
}
