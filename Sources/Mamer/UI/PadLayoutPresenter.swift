import AppKit

/// Makes the controls pane for Preferences and opens it for one game from
/// Get Info.
@MainActor
final class PadLayoutPresenter {
    private let store: PadLayoutStore
    private let finder: PadFinder
    private let watcher: JoystickWatcher
    /// Executables of the set-up emulators, by `BackendID`.
    private let executables: [String: String]

    init(
        store: PadLayoutStore, finder: PadFinder = MousePadFinderImpl(), watcher: JoystickWatcher = JoystickWatcherImpl(),
        executables: [String: String]
    ) {
        self.store = store
        self.finder = finder
        self.watcher = watcher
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
            ? "This game has its own controller changes."
            : "Uses the \(game.consoleTitle) layout from Preferences."
    }

    /// The pane for all consoles; nil when no emulator that takes layouts
    /// is set up.
    func makeControlsPane() -> ControlsPaneController? {
        let subjects = consoles.compactMap { console in
            PadEmulator.all.first { executables[$0.id] != nil && $0.consoleKeys.contains(console.key) }
                .flatMap { subject(.console(key: console.key), title: console.title, emulator: $0) }
        }
        return subjects.isEmpty ? nil : ControlsPaneController(subjects: subjects, store: store)
    }

    func editGame(_ game: GameDefinition, on window: NSWindow, onClose: @escaping () -> Void) {
        guard let emulator = PadEmulator.emulator(id: game.emulatorID, consoleKey: game.consoleKey),
              let subject = subject(
                  .game(id: game.id, consoleKey: game.consoleKey), title: game.displayTitle, emulator: emulator
              ) else { return }
        let pane = ControlsPaneController(subjects: [subject], store: store)
        window.beginSheet(NSWindow(contentViewController: GameControlsSheetController(pane: pane, onClose: onClose)))
    }

    private func subject(_ scope: PadLayoutScope, title: String, emulator: PadEmulator) -> ControlsPaneController.Subject? {
        guard let executable = executables[emulator.id] else { return nil }
        let finder = finder, watcher = watcher
        return ControlsPaneController.Subject(
            scope: scope, title: title, playerCount: emulator.playerCount,
            listPads: { await Task.detached { finder.pads(seenBy: emulator, executable: executable) }.value },
            takes: { emulator.takes($0, asController: $1) },
            takesLayouts: { emulator.takesLayouts(for: $0) },
            watchJoysticks: { watcher.readings(seenBy: emulator, executable: executable) },
            realControllers: emulator.realControllers,
            pairingHelp: emulator.pairingHelp,
            multitap: emulator.multitaps[scope.consoleKey]
        )
    }
}
