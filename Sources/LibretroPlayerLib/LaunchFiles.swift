import FileAccess
import Foundation
import GameContents
import PlayerControl

/// Makes what a core opens to start a game that it does not open by itself.
public protocol LaunchFileMaking {
    /// Writes to `folder`, an empty one, and returns the file to open. The game
    /// itself is only read; `saves` is where the core keeps what it changes.
    func write(for game: URL, saves: URL, to folder: URL) throws -> URL
}

extension LaunchFileKind {
    public func maker(disk: FileSystem & FileDescribing, archives: ZipDirectoryReading) -> LaunchFileMaking {
        switch self {
        case .dosDrive: DOSLaunchFilesImpl(disk: disk, archives: archives)
        }
    }
}
