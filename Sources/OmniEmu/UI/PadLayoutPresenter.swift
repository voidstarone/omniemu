import AppKit

/// Makes the controls pane for Preferences and opens it for one game from
/// Get Info.
@MainActor
final class PadLayoutPresenter {
    private let store: PadLayoutStore
    private let finder: PadFinder
    private let watcher: JoystickWatcher
    private let tvPads: TVPadReading
    private let paneServices: ControlsPaneServices
    /// Whether the buttons of light guns can be set, next to those of pads.
    var offersLightGuns = false
    /// Executables of the set-up emulators, by `BackendID`.
    var executables: [String: String]
    /// What the consoles and their controllers are called.
    var consoleNames: ConsoleNames
    /// Which emulator runs which console, as only that one's layouts count.
    var emulatorSelection: ConsoleEmulatorSelection

    init(
        store: PadLayoutStore, finder: PadFinder, watcher: JoystickWatcher, tvPads: TVPadReading,
        executables: [String: String], consoleNames: ConsoleNames,
        emulatorSelection: ConsoleEmulatorSelection, paneServices: ControlsPaneServices
    ) {
        self.store = store
        self.finder = finder
        self.watcher = watcher
        self.tvPads = tvPads
        self.executables = executables
        self.consoleNames = consoleNames
        self.emulatorSelection = emulatorSelection
        self.paneServices = paneServices
    }

    /// Consoles whose controllers can be rebound with the emulators the
    /// user has set up.
    var consoles: [ConsoleCatalog.Console] {
        ConsoleCatalog.all.filter { padEmulator(forConsoleKey: $0.key) != nil || takesGuns(consoleKey: $0.key) }
    }

    private func padEmulator(forConsoleKey key: String) -> PadEmulator? {
        let able = PadEmulator.all.filter { executables[$0.id] != nil && $0.consoleKeys.contains(key) }
        let runner = emulatorSelection.emulatorID(for: key)
        return able.first { $0.id == runner } ?? able.first
    }

    private func takesGuns(consoleKey key: String) -> Bool {
        offersLightGuns && GunEmulator.all.contains { executables[$0.id] != nil && $0.consoleKeys.contains(key) }
    }

    private func padEmulator(for game: GameDefinition) -> PadEmulator? {
        PadEmulator.emulator(id: game.emulatorID, consoleKey: game.consoleKey)
    }

    private func gunKeys(for game: GameDefinition) -> [String] {
        offersLightGuns ? GunEmulator.gunKeys(for: game) : []
    }

    func canEdit(_ game: GameDefinition) -> Bool {
        executables[game.emulatorID] != nil && (padEmulator(for: game) != nil || !gunKeys(for: game).isEmpty)
    }

    /// One line on how a game's layout relates to its system's.
    func summary(for game: GameDefinition) -> String {
        store.hasChanges(for: game.padLayoutScope)
            ? String(localized: "This game has its own controller changes.")
            : String(localized: "Uses the \(game.consoleTitle) layout from Preferences.")
    }

    /// The pane for all consoles; nil when no emulator that takes layouts
    /// is set up.
    func makeControlsPane() -> ControlsPaneController? {
        let subjects = consoles.compactMap { console in
            subject(
                .console(key: console.key), title: consoleNames.name(of: console), emulator: padEmulator(forConsoleKey: console.key),
                guns: takesGuns(consoleKey: console.key) ? ConsoleGunCatalog.keys(forConsoleKey: console.key) : []
            )
        }
        return subjects.isEmpty ? nil : makePane(subjects)
    }

    func editGame(_ game: GameDefinition, on window: NSWindow, onClose: @escaping () -> Void) {
        guard canEdit(game), let subject = subject(
            game.padLayoutScope, title: game.displayTitle, emulator: padEmulator(for: game),
            guns: gunKeys(for: game)
        ) else { return }
        let pane = makePane([subject])
        window.beginSheet(NSWindow(contentViewController: GameControlsSheetController(pane: pane, onClose: onClose)))
    }

    private func makePane(_ subjects: [ControlsPaneController.Subject]) -> ControlsPaneController {
        ControlsPaneController(subjects: subjects, store: store, services: paneServices, region: consoleNames.region)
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
        let finder = finder, watcher = watcher, tvPads = tvPads
        return ControlsPaneController.Subject(
            scope: scope, title: title, playerCount: emulator.playerCount,
            listPads: {
                let own = await Task.detached { finder.pads(seenBy: emulator, executable: executable) }.value
                guard emulator.takesPadsLater else { return own }
                // Layouts go by the kind of pad, so one of each will do.
                let families = await Set(tvPads.pads.map(\.family)).subtracting(own.filter(\.isPlayable).map(\.reference).filter(\.isGamepad).map(\.family))
                return own + PadFamily.allCases.filter(families.contains).map(ConnectedPad.init(family:))
            },
            takes: { emulator.takes($0, asController: $1) },
            takesLayouts: { emulator.takesLayouts(for: $0) },
            watchJoysticks: { watcher.readings(seenBy: emulator, executable: executable) },
            realControllers: emulator.realControllers,
            pairingHelp: emulator.pairingHelp,
            multitap: emulator.multitaps[scope.consoleKey],
            capture: emulator.id == BackendID.libretro
                ? LibretroSystem.system(forConsoleKey: scope.consoleKey)?.capture?.kind : nil,
            guns: guns,
            emulator: emulator
        )
    }
}
