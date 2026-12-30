import Foundation

/// How readily the volumes games are on can be read: this Mac's disks before
/// network shares, and those before drives that are not there. Goes by the
/// path alone, as a share that stopped answering would hold up a question.
struct MediaPlaces: Equatable, Sendable {
    enum Reach: Int, Comparable, Sendable {
        case local, network, missing

        static func < (a: Reach, b: Reach) -> Bool { a.rawValue < b.rawValue }
    }

    /// Where every connected volume is mounted.
    var mounted: Set<String> = []
    /// Those of them that are network shares.
    var network: Set<String> = []

    func reach(of file: URL) -> Reach {
        let path = file.path
        // Shares can be mounted anywhere.
        if network.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return .network }
        guard let root = LibraryVolumeTracker.volumeRoot(path) else { return .local }
        return mounted.contains(root) ? .local : .missing
    }
}

extension VolumeListing {
    var mediaPlaces: MediaPlaces { MediaPlaces(mounted: mountedVolumeRoots(), network: mountedNetworkRoots()) }
}
