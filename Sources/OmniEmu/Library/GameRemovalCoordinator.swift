import Foundation

enum GameRemovalChoice: Equatable {
    /// Out of the library; the files stay.
    case listing
    case listingAndFiles
}

/// Asks before a game goes and tells what came of it.
@MainActor
protocol GameRemovalPrompting {
    /// Nil when the user thinks better of it.
    func chooseRemoval(of game: GameDefinition, canDeleteFiles: Bool) -> GameRemovalChoice?
    func confirmPermanentDeletion(of game: GameDefinition, _ deletion: GameFileDeletion) -> Bool
    func reportKept(_ files: [URL])
    func reportFailure(of game: GameDefinition, _ error: Error)
}

/// What removing games needs of the library.
@MainActor
protocol RemovableGameListing: AnyObject {
    var entries: [GameDefinition] { get }
    func remove(_ game: GameDefinition, filesAreGone: Bool)
    func scan(emulatorIDs: Set<String>?)
}

extension GameLibrary: RemovableGameListing {}

/// Takes a game out of the library.
@MainActor
protocol GameRemoving: AnyObject {
    func remove(_ game: GameDefinition)
}

/// Asks what should go, then removes the listing and, when the user wants
/// that too, the game's files.
@MainActor
final class GameRemovalCoordinator: GameRemoving {
    private let library: RemovableGameListing
    private let deleter: GameFileDeleting
    private let prompts: GameRemovalPrompting
    private var last: Task<Void, Never>?

    init(library: RemovableGameListing, deleter: GameFileDeleting, prompts: GameRemovalPrompting) {
        self.library = library
        self.deleter = deleter
        self.prompts = prompts
    }

    func remove(_ game: GameDefinition) {
        switch prompts.chooseRemoval(of: game, canDeleteFiles: game.available) {
        case nil: break
        case .listing: library.remove(game, filesAreGone: false)
        case .listingAndFiles:
            let previous = last
            last = Task {
                await previous?.value
                await removeWithFiles(game)
            }
        }
    }

    /// Returns once every removal so far is done.
    func finish() async { await last?.value }

    private func removeWithFiles(_ game: GameDefinition) async {
        let deleter = deleter
        let needed = library.entries.filter { $0.id != game.id }.flatMap(\.mediaChoices).map(\.url)
        let deletion: GameFileDeletion
        do {
            deletion = try await BackgroundDiskWork.value {
                Result { try deleter.deletion(of: game, needed: needed) }
            }.get()
        } catch {
            prompts.reportFailure(of: game, error)
            return
        }
        guard deletion.goesToTrash || prompts.confirmPermanentDeletion(of: game, deletion) else { return }
        do {
            try await BackgroundDiskWork.value { Result { try deleter.delete(deletion) } }.get()
        } catch {
            prompts.reportFailure(of: game, error)
            // Some of its files may be gone.
            library.scan(emulatorIDs: [game.emulatorID])
            return
        }
        library.remove(game, filesAreGone: deletion.kept.isEmpty)
        if !deletion.kept.isEmpty { prompts.reportKept(deletion.kept) }
    }
}
