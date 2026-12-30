import Foundation

/// Plays games that are folders without what macOS leaves in them on network
/// drives: The Shoot, for one, opens every file it finds and gives up over
/// those. Nothing is copied or deleted; the game gets a folder of links to
/// its own files, for as long as it runs.
@MainActor
final class TidyGameFolderImpl: LocalGameStoring {
    typealias Disk = FileDescribing & FileWriting & SymbolicLinking & TemporaryDirectoryProviding

    private let disk: Disk
    private var folders: [String: URL] = [:]

    init(disk: Disk) { self.disk = disk }

    func localGame(
        for game: GameDefinition, progress: @escaping @MainActor (LocalCopyProgress) -> Void
    ) async throws -> GameDefinition {
        let source = game.mediaURL
        let work = Task.detached(priority: .userInitiated) { [disk] in try Self.tidyFolder(of: source, on: disk) }
        let folder = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        guard let folder else { return game }
        folders[source.path] = folder
        return game.loading(from: folder.appendingPathComponent(source.lastPathComponent, isDirectory: true))
    }

    func gameEnded(_ game: GameDefinition) {
        guard let folder = folders.removeValue(forKey: game.mediaURL.path) else { return }
        Task.detached { [disk] in
            do {
                // Takes the links, not what they lead to.
                try disk.removeItem(at: folder)
            } catch {
                NSLog("OmniEmu: cannot delete %@: %@", folder.path, error.localizedDescription)
            }
        }
    }

    /// Nil when nothing in `game` is in the way.
    private nonisolated static func tidyFolder(of game: URL, on disk: Disk) throws -> URL? {
        guard try disk.describe(game).isDirectory else { return nil }
        var files: [String] = [], folders = [""], pending = [""], hasClutter = false
        while let next = pending.popLast() {
            try Task.checkCancellation()
            for entry in try disk.describeContents(of: game.appendingPathComponent(next, isDirectory: true)) {
                let name = entry.url.lastPathComponent
                guard !GameFileSet.isClutter(name) else {
                    hasClutter = true
                    continue
                }
                let path = next.isEmpty ? name : "\(next)/\(name)"
                if entry.isDirectory {
                    folders.append(path)
                    pending.append(path)
                } else {
                    files.append(path)
                }
            }
        }
        guard hasClutter else { return nil }
        let root = disk.temporaryDirectory.appendingPathComponent("OmniEmu-\(UUID().uuidString)", isDirectory: true)
        let target = root.appendingPathComponent(game.lastPathComponent, isDirectory: true)
        do {
            for folder in folders {
                try disk.createDirectory(
                    at: target.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true
                )
            }
            for file in files {
                try Task.checkCancellation()
                try disk.createSymbolicLink(
                    at: target.appendingPathComponent(file), withDestinationURL: game.appendingPathComponent(file)
                )
            }
        } catch {
            try? disk.removeItem(at: root)
            throw error
        }
        return root
    }
}
