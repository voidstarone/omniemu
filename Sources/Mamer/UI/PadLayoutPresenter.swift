import AppKit

/// Makes the controls pane for Preferences and opens it for one game from
/// Get Info.
@MainActor
final class PadLayoutPresenter {
    private let store: PadLayoutStore
    private let finder: PadFinder
    private let watcher: JoystickWatcher
    private let paneServices: ControlsPaneServices
    /// Executables of the set-up emulators, by `BackendID`.
    var executables: [String: String]

    init(
        store: PadLayoutStore, finder: PadFinder, watcher: JoystickWatcher,
        executables: [String: String], paneServices: ControlsPaneServices
    ) {
        self.store = store
        self.finder = finder
        self.watcher = watcher
        self.executables = executables
        self.paneServices = paneServices
    }

    /// Consoles whose controllers can be rebound with the emulators the
    /// user has set up.
    var consoles: [ConsoleCatalog.Console] {
        ConsoleCatalog.all.filter { padEmulator(forConsoleKey: $0.key) != nil || takesGuns(consoleKey: $0.key) }
    }

    private func padEmulator(forConsoleKey key: String) -> PadEmulator? {
        PadEmulator.all.first { executables[$0.id] != nil && $0.consoleKeys.contains(key) }
    }

    private func takesGuns(consoleKey key: String) -> Bool {
        GunEmulator.all.contains { executables[$0.id] != nil && $0.consoleKeys.contains(key) }
    }

    private func padEmulator(for game: GameDefinition) -> PadEmulator? {
        PadEmulator.emulator(id: game.emulatorID, consoleKey: game.consoleKey)
    }

    func canEdit(_ game: GameDefinition) -> Bool {
        executables[game.emulatorID] != nil && (padEmulator(for: game) != nil || !GunEmulator.gunKeys(for: game).isEmpty)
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
            subject(
                .console(key: console.key), title: console.title, emulator: padEmulator(forConsoleKey: console.key),
                guns: takesGuns(consoleKey: console.key) ? ConsoleGunCatalog.keys(forConsoleKey: console.key) : []
            )
        }
        return subjects.isEmpty ? nil : ControlsPaneController(subjects: subjects, store: store, services: paneServices)
    }

    func editGame(_ game: GameDefinition, on window: NSWindow, onClose: @escaping () -> Void) {
        guard canEdit(game), let subject = subject(
            .game(id: game.id, consoleKey: game.consoleKey), title: game.displayTitle, emulator: padEmulator(for: game),
            guns: GunEmulator.gunKeys(for: game)
        ) else { return }
        let pane = ControlsPaneController(subjects: [subject], store: store, services: paneServices)
        window.beginSheet(NSWindow(contentViewController: GameControlsSheetController(pane: pane, onClose: onClose)))
    }

    /// - Parameter emulator: what takes pad layouts there, if anything does.
    private func subject(
        _ scope: PadLayoutScope, title: String, emulator: PadEmulator?, guns: [String]
    ) -> ControlsPaneController.Subject? {
        guard let emulator, let executable = executables[emulator.id] else {
            guard !guns.isEmpty else { return nil }
            return ControlsPaneController.Subject(
                scope: scope, title: title, playerCount: GunSDLIdentity.slots.count, listPads: { [] },
                guns: guns, takesPads: false
            )
        }
        let finder = finder, watcher = watcher
        return ControlsPaneController.Subject(
            scope: scope, title: title, playerCount: emulator.playerCount,
            listPads: { await Task.detached { finder.pads(seenBy: emulator, executable: executable) }.value },
            takes: { emulator.takes($0, asController: $1) },
            takesLayouts: { emulator.takesLayouts(for: $0) },
            watchJoysticks: { watcher.readings(seenBy: emulator, executable: executable) },
            realControllers: emulator.realControllers,
            pairingHelp: emulator.pairingHelp,
            multitap: emulator.multitaps[scope.consoleKey],
            guns: guns
        )
    }
}
