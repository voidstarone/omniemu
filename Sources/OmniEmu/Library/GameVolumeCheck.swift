import FileAccess
import Foundation

/// A volume a game is on that is not connected.
struct MissingVolume: Equatable, Sendable {
    let name: String
    /// Where it belongs, e.g. "/Volumes/media".
    let rootPath: String
    /// Where to connect to it; nil for drives, and for shares OmniEmu has
    /// not seen connected yet.
    var shareURL: URL?
}

/// Tells whether a file's volume is connected right now, whatever the last
/// scan found.
protocol GameVolumeChecking: Sendable {
    /// nil when the file can be reached.
    func missingVolume(of file: URL) async -> MissingVolume?
}

/// Goes by the list of mounted volumes and never asks a volume itself, as a
/// share that stopped answering would hold up the launch.
struct GameVolumeCheckImpl: GameVolumeChecking {
    private let disk: VolumeListing
    /// Reads the registry, which knows the addresses of shares.
    private let makeTracker: @Sendable () -> LibraryVolumeTracker

    init(disk: VolumeListing, makeTracker: @escaping @Sendable () -> LibraryVolumeTracker) {
        self.disk = disk
        self.makeTracker = makeTracker
    }

    func missingVolume(of file: URL) async -> MissingVolume? {
        guard let root = LibraryVolumeTracker.volumeRoot(file.path) else { return nil }
        return await BackgroundDiskWork.value { [disk, makeTracker] in
            guard !disk.mountedVolumeRoots().contains(root) else { return nil }
            let record = makeTracker().volume(at: root)
            return MissingVolume(
                name: record?.name ?? (root as NSString).lastPathComponent, rootPath: root, shareURL: record?.shareURL
            )
        }
    }
}
