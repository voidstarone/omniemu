import AppKit

/// Opens the pad layout sheet for a console or a game, wherever it was
/// asked for (Preferences, Get Info).
@MainActor
final class PadLayoutPresenter {
    private let store: PadLayoutStore
    private let finder: PadFinder
    /// Executables of the set-up emulators, by `BackendID`.
    private let executables: [String: String]

    init(store: PadLayoutStore, finder: PadFinder = PadFinderImpl(), executables: [String: String]) {
        self.store = store
        self.finder = finder
        self.executables = executables
    }

    /// Consoles whose controllers can be rebound with the emulators the
    /// user has set up.
    var consoles: [ConsoleCatalog.Console] {
        let keys = PadEmulator.all.filter { executables[$0.id] != nil }.reduce(into: Set<String>()) {
            $0.formUnion($1.consoleKeys)
        }
        return ConsoleCatalog.all.filter { keys.contains($0.key) }
    }

    func canEdit(_ game: GameDefinition) -> Bool {
        PadEmulator.emulator(id: game.emulatorID, consoleKey: game.consoleKey) != nil && executables[game.emulatorID] != nil
    }

    /// One line on how a game's layout relates to its system's.
    func summary(for game: GameDefinition) -> String {
        store.hasChanges(for: .game(id: game.id, consoleKey: game.consoleKey))
            ? "This game has its own button changes."
            : "Uses the \(game.consoleTitle) layout from Preferences."
    }

    func editConsole(_ console: ConsoleCatalog.Console, on window: NSWindow) {
        guard let emulator = PadEmulator.all.first(where: {
            executables[$0.id] != nil && $0.consoleKeys.contains(console.key)
        }) else { return }
        present(.console(key: console.key), title: "\(console.title) controllers", emulator: emulator, on: window)
    }

    func editGame(_ game: GameDefinition, on window: NSWindow, onSave: @escaping () -> Void) {
        guard let emulator = PadEmulator.emulator(id: game.emulatorID, consoleKey: game.consoleKey) else { return }
        present(
            .game(id: game.id, consoleKey: game.consoleKey),
            title: "Controllers for \(game.displayTitle)",
            emulator: emulator, on: window, onSave: onSave
        )
    }

    private func present(
        _ scope: PadLayoutScope, title: String, emulator: PadEmulator, on window: NSWindow, onSave: @escaping () -> Void = {}
    ) {
        guard let model = ConsoleControllerCatalog.controller(forConsoleKey: scope.consoleKey),
              let executable = executables[emulator.id] else { return }
        let finder = finder
        let sheet = PadLayoutSheetController(
            subject: .init(scope: scope, title: title, playerCount: emulator.playerCount, consoleModel: model),
            store: store,
            listPads: { await Task.detached { finder.pads(seenBy: emulator, executable: executable) }.value },
            onSave: onSave
        )
        window.beginSheet(NSWindow(contentViewController: sheet))
    }
}
