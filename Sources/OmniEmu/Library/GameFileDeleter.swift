import Foundation

/// What deleting a game's files comes to.
struct GameFileDeletion: Equatable, Sendable {
    /// Files, and folders to delete whole.
    let items: [URL]
    /// The game's files that other games need too.
    let kept: [URL]
    /// In bytes, of `items`.
    let size: Int64
    /// False when a drive has no Trash, so that deleting is for good.
    let goesToTrash: Bool
}

enum GameFileDeletionError: LocalizedError {
    /// A playlist or cue sheet names files outside the game's folder.
    case scattered
    case folderMissing(URL)

    var errorDescription: String? {
        switch self {
        case .scattered:
            String(localized: "The game’s files are spread over several folders. Delete them in the Finder.")
        case .folderMissing(let folder):
            String(localized: "The folder “\(folder.path)” cannot be found.")
        }
    }
}

/// Deletes the files games consist of. Blocks on disk I/O.
protocol GameFileDeleting: Sendable {
    /// - Parameter needed: the files of the games that stay.
    func deletion(of game: GameDefinition, needed: [URL]) throws -> GameFileDeletion
    func delete(_ deletion: GameFileDeletion) throws
}

struct GameFileDeleterImpl: GameFileDeleting {
    /// Progress in the game, which outlives its files.
    private static let saves: Set<String> = ["srm", "sav", "rtc"]

    let files: FileSystem & FileDescribing & FileTrashing

    func deletion(of game: GameDefinition, needed: [URL]) throws -> GameFileDeletion {
        // Hard disk images are in a folder named after the set.
        let hasSetFolders = EmulatorBackend.listsSets(emulatorID: game.emulatorID, consoleKey: game.consoleKey)
        var sizes: [URL: Int64] = [:]
        var order: [URL] = []
        for choice in game.mediaChoices {
            let folderNames = hasSetFolders ? [choice.url.deletingPathExtension().lastPathComponent] : []
            for item in try items(of: choice.url, folderNames: folderNames) where sizes[item.url] == nil {
                sizes[item.url] = item.size
                order.append(item.url)
            }
        }
        let neededPaths = needed.map(\.path)
        let kept = order.filter { Self.isNeeded($0.path, by: neededPaths) }
        let items = order.filter { !kept.contains($0) }
        return GameFileDeletion(
            items: items, kept: kept,
            size: items.reduce(0) { $0 + (sizes[$1] ?? 0) },
            goesToTrash: items.allSatisfy(files.hasTrash)
        )
    }

    func delete(_ deletion: GameFileDeletion) throws {
        for item in deletion.items {
            if deletion.goesToTrash {
                try files.trashItem(at: item)
            } else {
                try files.removeItem(at: item)
            }
        }
    }

    /// Nothing for a file that is gone already.
    private func items(of media: URL, folderNames: [String]) throws -> [(url: URL, size: Int64)] {
        let set: GameFileSet
        do {
            let file = GameFileSet.file(opening: media, on: files)
            guard files.fileExists(atPath: file.path) else {
                let folder = file.deletingLastPathComponent()
                // A drive that went away takes the folder with it.
                guard files.fileExists(atPath: folder.path) else { throw GameFileDeletionError.folderMissing(folder) }
                return []
            }
            set = try GameFileSet(game: media, folderNames: folderNames, on: files)
        } catch GameFileSet.Failure.scattered {
            throw GameFileDeletionError.scattered
        }
        let folders = set.directories.filter { !$0.contains("/") }
        let whole = folders.map { name in
            (
                url: set.folder.appendingPathComponent(name, isDirectory: true),
                size: set.files.filter { $0.path.hasPrefix(name + "/") }.reduce(Int64(0)) { $0 + $1.size }
            )
        }
        let single = set.files
            .filter { file in !folders.contains { file.path.hasPrefix($0 + "/") } }
            .filter { !Self.saves.contains(($0.path as NSString).pathExtension.lowercased()) }
            .map { (url: set.folder.appendingPathComponent($0.path, isDirectory: false), size: $0.size) }
        return single + whole
    }

    /// Other games may be in the same folder, or in the same archive, which
    /// RetroArch playlists write as "games.zip#game.nes".
    private static func isNeeded(_ path: String, by needed: [String]) -> Bool {
        needed.contains { $0 == path || $0.hasPrefix(path + "/") || $0.hasPrefix(path + "#") }
    }
}
