import FileAccess
import Foundation
import PlayerControl

/// Keeps a game's speedrun timer from one time it is played to the next.
public protocol RunTimerStoring: Sendable {
    /// Nil when there is none.
    func load() -> RunTimer?
    func save(_ timer: RunTimer) throws
}

public struct RunTimerStoreImpl: RunTimerStoring {
    private let file: URL
    private let disk: FileSystem

    public init(file: URL, disk: FileSystem) {
        self.file = file
        self.disk = disk
    }

    public func load() -> RunTimer? {
        (try? disk.readData(from: file)).flatMap { try? JSONDecoder().decode(RunTimer.self, from: $0) }
    }

    public func save(_ timer: RunTimer) throws {
        try disk.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try disk.writeData(JSONEncoder().encode(timer), to: file, options: .atomic)
    }
}
