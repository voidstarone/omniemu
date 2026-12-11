import Foundation

/// One file or folder the user dragged into the library, and the emulator
/// that runs it.
struct ManualMedia: Codable, Hashable, Sendable {
    let path: String
    let emulatorID: String

    var url: URL { URL(fileURLWithPath: path) }
}

/// What the library needs from the dragged-in media: the files each
/// emulator lists besides its scanned directories.
protocol ManualMediaSource: Sendable {
    func media(for emulatorID: String) -> [ManualMedia]
}

/// Persists the media the user dragged into the library (Application
/// Support/manual-games.json). Each one lists as its own game, outside the
/// duplicate grouping, so a dragged-in copy always shows.
///
/// Read by the providers' scanners off the main actor while the library
/// adds and removes on it, so access is serialized by a lock.
final class ManualMediaStore: ManualMediaSource, @unchecked Sendable {
    private let file: JSONFileStore<[ManualMedia]>
    private let lock = NSLock()
    private var entries: [ManualMedia]

    init(paths: AppPaths = .defaultPaths(), fileURL: URL? = nil, fs: FileSystem = DefaultFileSystem()) {
        file = JSONFileStore<[ManualMedia]>(
            fileURL: fileURL ?? paths.supportDirectory.appendingPathComponent("manual-games.json"),
            fs: fs,
            label: "ManualMediaStore"
        )
        entries = file.load() ?? []
    }

    func media(for emulatorID: String) -> [ManualMedia] {
        lock.withLock { entries.filter { $0.emulatorID == emulatorID } }
    }

    func contains(path: String, emulatorID: String) -> Bool {
        lock.withLock { entries.contains(ManualMedia(path: path, emulatorID: emulatorID)) }
    }

    /// Adds the media; one already present is not added twice.
    func add(_ media: [ManualMedia]) {
        save { entries in
            for item in media where !entries.contains(item) {
                entries.append(item)
            }
        }
    }

    func remove(_ media: ManualMedia) {
        save { $0.removeAll { $0 == media } }
    }

    private func save(_ mutate: (inout [ManualMedia]) -> Void) {
        let snapshot = lock.withLock {
            mutate(&entries)
            return entries
        }
        file.save(snapshot)
    }
}
