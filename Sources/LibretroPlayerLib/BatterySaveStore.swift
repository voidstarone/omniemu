import Foundation

/// Keeps one game's battery-backed memory on disk, in the raw `.srm` format
/// RetroArch also uses.
public final class BatterySaveStore {
    public let file: URL
    /// What the file holds; nil before anything was loaded or saved.
    private var stored: Data?

    public init(directory: URL, game: URL) {
        file = directory
            .appendingPathComponent(game.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("srm")
    }

    /// The saved memory, or nil for a game never saved. An unreadable file
    /// throws: starting without it would later overwrite the player's save.
    public func load() throws -> Data? {
        do {
            stored = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            stored = nil
        }
        return stored
    }

    /// Notes the memory a game without a save starts with, so an untouched
    /// game leaves no file behind.
    public func setBaseline(_ memory: Data) {
        if stored == nil { stored = memory }
    }

    /// Writes `memory` when it changed since the last load or save.
    public func save(_ memory: Data) throws {
        guard memory != stored else { return }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try memory.write(to: file, options: .atomic)
        stored = memory
    }
}
