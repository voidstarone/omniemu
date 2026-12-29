import Foundation

/// Remembers the games the user took out of the library while their files
/// stayed, so a scan that finds the files again does not list them
/// (Application Support/removed-games.json). Goes by file: a game keeps out
/// whichever emulator finds it.
@MainActor
final class RemovedGameStore {
    private let file: JSONFileStore<[String]>
    private var paths: Set<String>

    init(paths: AppPaths, fs: FileSystem) {
        file = JSONFileStore<[String]>(
            fileURL: paths.supportDirectory.appendingPathComponent("removed-games.json", isDirectory: false),
            fs: fs,
            label: "RemovedGameStore"
        )
        self.paths = Set(file.load() ?? [])
    }

    var isEmpty: Bool { paths.isEmpty }

    /// Whether every file the listing stands for was removed.
    func holds(_ game: GameDefinition) -> Bool {
        !paths.isEmpty && game.mediaChoices.allSatisfy { paths.contains($0.url.path) }
    }

    func add(_ game: GameDefinition) {
        change(to: paths.union(game.mediaChoices.map(\.url.path)))
    }

    /// The files list again from the next scan on.
    func forget(_ files: [URL]) {
        change(to: paths.subtracting(files.map(\.path)))
    }

    func forgetAll() { change(to: []) }

    private func change(to new: Set<String>) {
        guard new != paths else { return }
        paths = new
        file.save(new.sorted())
    }
}
