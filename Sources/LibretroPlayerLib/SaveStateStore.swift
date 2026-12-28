import FileAccess
import Foundation
import PlayerControl

/// One kept state.
public struct SavedState: Equatable, Sendable {
    public let file: URL
    public let date: Date
    /// A PNG of the game at that moment; it may be missing.
    public var picture: URL { file.deletingPathExtension().appendingPathExtension("png") }
}

/// Reads and writes one game's save states.
public struct SaveStateStore: Sendable {
    public let files: PlayerStateFiles
    private let disk: FileSystem

    public init(files: PlayerStateFiles, disk: FileSystem) {
        self.files = files
        self.disk = disk
    }

    public var hasQuickState: Bool { disk.fileExists(atPath: files.quick.path) }

    public func write(_ state: Data, to file: URL) throws {
        try disk.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try disk.writeData(StateArchive.pack(state), to: file, options: .atomic)
    }

    public func read(_ file: URL) throws -> Data {
        try StateArchive.unpack(disk.readData(from: file))
    }

    // MARK: - The library

    /// Keeps `state` beside the earlier ones.
    @discardableResult
    public func add(_ state: Data, picture: Data?, date: Date) throws -> SavedState {
        let name = Self.formatter().string(from: date)
        let saved = SavedState(file: files.library.appendingPathComponent(name).appendingPathExtension("state"), date: date)
        try write(state, to: saved.file)
        // A state without its picture is still worth keeping.
        if let picture { try? disk.writeData(picture, to: saved.picture, options: .atomic) }
        return saved
    }

    /// The kept states, newest first.
    public func all() -> [SavedState] {
        let formatter = Self.formatter()
        let found = try? disk.contentsOfDirectory(at: files.library, includingPropertiesForKeys: nil, options: [])
        return (found ?? [])
            .filter { $0.pathExtension == "state" }
            .compactMap { file in
                formatter.date(from: file.deletingPathExtension().lastPathComponent).map { SavedState(file: file, date: $0) }
            }
            .sorted { $0.date > $1.date }
    }

    public func delete(_ state: SavedState) throws {
        try disk.removeItem(at: state.file)
        try? disk.removeItem(at: state.picture)
    }

    /// Universal time, so names keep their order when clocks change.
    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return formatter
    }
}
