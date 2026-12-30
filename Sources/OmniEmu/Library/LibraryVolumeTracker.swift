import Foundation

/// A removable or network volume that library media lives on, persisted so
/// OmniEmu can name the drives that are disconnected when their games are
/// missing from a scan.
struct LibraryVolume: Codable, Hashable, Sendable {
    var name: String
    /// Mount point, e.g. "/Volumes/media".
    var rootPath: String
    /// Volume UUID when available, so a drive remounted under a different
    /// name still counts as present.
    var uuid: String?
    /// True for network shares (volumeIsLocal == false).
    var isNetwork: Bool
    var gameCount: Int
    var biosCount: Int
    var lastSeen: Date
    /// Address to connect a network share again, without a password.
    var shareURL: URL?
}

/// Reads volume-level properties from a media file's URL. Volume resource
/// keys are documented to resolve from any file URL on that volume.
enum VolumeInspector {
    struct Descriptor: Sendable, Equatable {
        let rootPath: String
        let name: String
        let uuid: String?
        let isNetwork: Bool
        var shareURL: URL?
    }

    /// Descriptor for the file's volume, or nil when the volume is internal
    /// and local — a drive that cannot be unplugged — or when the lookup
    /// fails (unmounted volume, missing file).
    nonisolated static func classify(_ fileURL: URL) -> Descriptor? {
        let keys: Set<URLResourceKey> = [
            .volumeURLKey, .volumeNameKey, .volumeUUIDStringKey,
            .volumeIsLocalKey, .volumeIsInternalKey, .volumeURLForRemountingKey,
        ]
        guard let values = try? fileURL.resourceValues(forKeys: keys) else { return nil }
        guard let volumeURL = values.volume,
              let isLocal = values.volumeIsLocal,
              shouldTrack(isInternal: values.volumeIsInternal, isLocal: isLocal) else { return nil }
        return Descriptor(
            rootPath: volumeURL.path,
            name: values.volumeName ?? volumeURL.lastPathComponent,
            uuid: values.volumeUUIDString,
            isNetwork: !isLocal,
            shareURL: isLocal ? nil : values.volumeURLForRemounting
        )
    }

    /// Whether the file is on a network share.
    nonisolated static func isNetwork(_ fileURL: URL) -> Bool {
        classify(fileURL)?.isNetwork == true
    }

    /// External drives, disk images and network shares are tracked; the boot
    /// and internal volumes are not. macOS does not say whether a network
    /// share is internal.
    nonisolated static func shouldTrack(isInternal: Bool?, isLocal: Bool) -> Bool {
        !isLocal || isInternal == false
    }
}

/// Persists which library media lives on removable or network volumes, so a
/// disconnected drive can be reported when the game list comes up short.
final class LibraryVolumeTracker {
    private let registryURL: URL
    private let fs: FileSystem
    private let now: () -> Date
    private var records: [LibraryVolume] = []

    init(paths: AppPaths, fs: FileSystem, now: @escaping () -> Date = Date.init) {
        self.now = now
        self.registryURL = paths.supportDirectory.appendingPathComponent("volumes.json")
        self.fs = fs
        load()
    }

    func volume(at rootPath: String) -> LibraryVolume? {
        records.first { $0.rootPath == rootPath }
    }

    /// Records whose volume is not currently mounted, name-sorted. A record
    /// with a UUID counts as present when that UUID is mounted anywhere, so
    /// a drive remounted under a different name does not prompt.
    func missingVolumes(mountedRootPaths: Set<String>, mountedUUIDs: Set<String>) -> [LibraryVolume] {
        Self.missing(records, mountedRootPaths: mountedRootPaths, mountedUUIDs: mountedUUIDs)
    }

    nonisolated static func missing(
        _ records: [LibraryVolume],
        mountedRootPaths: Set<String>,
        mountedUUIDs: Set<String>
    ) -> [LibraryVolume] {
        records
            .filter { record in
                if mountedRootPaths.contains(record.rootPath) { return false }
                if let uuid = record.uuid, mountedUUIDs.contains(uuid) { return false }
                return true
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Placeholder records for referenced volumes that are unmounted but have
    /// no registry record — the first run after a drive disappears, when the
    /// registry has never seen it mounted. Named from the mount path and
    /// counted from cached entries still referencing the volume, so the
    /// prompt can name the drive even with an empty registry. No UUID is
    /// known yet, so a drive remounted under a different name still prompts
    /// until a mounted session records its UUID.
    nonisolated static func missingPlaceholders(
        referencedRoots: Set<String>,
        entries: [GameDefinition],
        mountedRootPaths: Set<String>,
        recordedRoots: Set<String>,
        now: Date = Date()
    ) -> [LibraryVolume] {
        referencedRoots
            .filter { !mountedRootPaths.contains($0) && !recordedRoots.contains($0) }
            .map { root in
                var games = 0
                var bios = 0
                for entry in entries where entry.mediaURL.path.hasPrefix(root + "/") {
                    if entry.isBios { bios += 1 } else { games += 1 }
                }
                return LibraryVolume(
                    name: (root as NSString).lastPathComponent,
                    rootPath: root,
                    uuid: nil,
                    isNetwork: false,
                    gameCount: games,
                    biosCount: bios,
                    lastSeen: now
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Final check before prompting: drops volumes that are mounted now, and
    /// volumes that still have a reachable configured media directory —
    /// mounts can complete while the app starts, and a share remounted under
    /// a new name keeps its files visible to the scanner. Directory
    /// existence is authoritative over registry and mount snapshots.
    nonisolated static func stillMissing(
        _ volumes: [LibraryVolume],
        mountedRootPaths: Set<String>,
        mediaDirectoryPaths: [String],
        directoryExists: @Sendable (String) -> Bool
    ) -> [LibraryVolume] {
        volumes.filter { volume in
            if mountedRootPaths.contains(volume.rootPath) { return false }
            let hasLiveDirectory = mediaDirectoryPaths.contains { path in
                path.hasPrefix(volume.rootPath + "/") && directoryExists(path)
            }
            return !hasLiveDirectory
        }
    }

    /// Rebuilds the registry from library entries. Volumes seen now get
    /// fresh counts; records for referenced roots that produced no entries
    /// keep their data so the disconnect prompt can name them. Records whose
    /// root is no longer referenced by any configured directory are dropped.
    func refresh(
        from entries: [GameDefinition],
        referencedRoots: Set<String>,
        classifier: @Sendable (URL) -> VolumeInspector.Descriptor?
    ) {
        let grouped = Self.groupByVolume(entries, classifier: classifier)
        let now = now()

        // One record per referenced root: an existing record is updated in
        // place (keeping its position), a newly seen root is appended.
        var updated: [LibraryVolume] = records
            .filter { referencedRoots.contains($0.rootPath) }
            .map { record in
                guard let info = grouped[record.rootPath] else { return record }
                var record = record
                record.name = info.descriptor.name
                record.uuid = info.descriptor.uuid
                record.isNetwork = info.descriptor.isNetwork
                record.gameCount = info.games
                record.biosCount = info.bios
                record.lastSeen = now
                record.shareURL = info.descriptor.shareURL
                return record
            }
        let known = Set(updated.map(\.rootPath))
        let added = grouped
            .filter { referencedRoots.contains($0.key) && !known.contains($0.key) }
            .sorted { $0.key < $1.key }
            .map { root, info in
                LibraryVolume(
                    name: info.descriptor.name,
                    rootPath: root,
                    uuid: info.descriptor.uuid,
                    isNetwork: info.descriptor.isNetwork,
                    gameCount: info.games,
                    biosCount: info.bios,
                    lastSeen: now,
                    shareURL: info.descriptor.shareURL
                )
            }
        updated.append(contentsOf: added)
        records = updated
        persist()
    }

    /// Groups entries by their volume root with game and BIOS counts.
    /// Entries whose volume is untracked or unreadable are skipped.
    nonisolated static func groupByVolume(
        _ entries: [GameDefinition],
        classifier: @Sendable (URL) -> VolumeInspector.Descriptor?
    ) -> [String: (descriptor: VolumeInspector.Descriptor, games: Int, bios: Int)] {
        var result: [String: (VolumeInspector.Descriptor, Int, Int)] = [:]
        for entry in entries {
            guard let descriptor = classifier(entry.mediaURL) else { continue }
            var current = result[descriptor.rootPath] ?? (descriptor, 0, 0)
            if entry.isBios {
                current.2 += 1
            } else {
                current.1 += 1
            }
            result[descriptor.rootPath] = current
        }
        return result
    }

    /// Volume roots referenced by configured media and artwork directories.
    /// Works without the filesystem: macOS mounts removable and network
    /// volumes under /Volumes, so the mount point is recoverable from the
    /// path even while the drive is disconnected.
    nonisolated static func referencedVolumeRoots(
        mediaDirectories: [MediaDirectoryConfig],
        artworkDirectories: [String]
    ) -> Set<String> {
        var roots = Set<String>()
        for path in mediaDirectories.map(\.path) + artworkDirectories {
            if let root = volumeRoot(path) {
                roots.insert(root)
            }
        }
        return roots
    }

    /// "/Volumes/<name>/..." -> "/Volumes/<name>"; nil for local paths.
    /// Splits the text only: `URL(fileURLWithPath:)` asks the disk whether
    /// the path is a directory, which hangs on a share that stopped answering.
    nonisolated static func volumeRoot(_ path: String) -> String? {
        let expanded = (path as NSString).expandingTildeInPath
        let components = (expanded as NSString).pathComponents
        guard components.count >= 3, components[1] == "Volumes", !components[2].isEmpty else { return nil }
        return "/" + components[1] + "/" + components[2]
    }

    // MARK: - Persistence

    /// The registry is regenerable, so a corrupt file is just overwritten on
    /// the next refresh rather than quarantined.
    private func load() {
        guard let data = try? fs.readData(from: registryURL),
              let decoded = try? JSONDecoder().decode([LibraryVolume].self, from: data) else { return }
        records = decoded
    }

    private func persist() {
        do {
            try fs.createDirectory(at: registryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.pretty.encode(records)
            try fs.writeData(data, to: registryURL, options: .atomic)
        } catch {
            NSLog("LibraryVolumeTracker persist failed: %@", error.localizedDescription)
        }
    }
}
