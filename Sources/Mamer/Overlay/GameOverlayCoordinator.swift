import Foundation

/// The game a running overlay session belongs to.
struct GameOverlaySession: Equatable {
    let game: GameDefinition
    let emulatorName: String
    let pid: Int32
    let startedAt: Date
}

/// Draws the overlay and reports what the user does to it.
@MainActor
protocol GameOverlayDisplaying: AnyObject {
    var onCommand: ((GameOverlayCommand) -> Void)? { get set }
    /// A menu entry was clicked.
    var onChoose: ((GameOverlayMenu.Item) -> Void)? { get set }
    func show(_ session: GameOverlaySession, menu: GameOverlayMenu)
    func update(_ menu: GameOverlayMenu)
    /// Tells the user why an entry could not be carried out.
    func showNotice(_ text: String)
    func hide()
}

/// The Steam-style in-game overlay: Shift-Tab or the controller's PS / Xbox
/// button freezes the running game and shows a menu above it. Inputs are
/// watched only while a game runs.
@MainActor
final class GameOverlayCoordinator {
    typealias Scheduler = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void

    /// How long an emulator gets to write its state and exit. PlayStation 2
    /// states take seconds on a slow disk.
    static let saveTimeout: TimeInterval = 20
    /// How long a thawed game gets to take the keyboard back.
    static let menuKeyDelay: TimeInterval = 0.25

    private enum State: Equatable {
        case playing
        case open(GameOverlayMenu)
        /// The overlay stays up while the thawed game saves and quits.
        case saving
    }

    private let display: GameOverlayDisplaying
    private let menuShortcuts: EmulatorMenuShortcutReading
    private let hotKey: GlobalHotKey
    private let homeButton: HomeButtonMonitor
    private let gamepad: GameOverlayGamepadInput
    private let frontmostApp: FrontmostAppObserver
    private let process: GameProcessPausing
    private let suspension: GameSuspending
    private let controls: RunningGameControlling?
    private let keySender: EmulatorKeySending
    private let ownPID: Int32
    private let schedule: Scheduler
    private let quitGame: @MainActor () -> Void
    /// The user chose to save and leave, but the game quit without a state.
    var onPlaceNotSaved: ((GameDefinition) -> Void)?

    private var session: GameOverlaySession?
    /// When the running game was asked to save and quit. Kept after a
    /// timeout: it may still do so late. Also why saving is offered once
    /// only: a second quit signal makes emulators exit without saving.
    private var saveRequestedAt: Date?
    private var state = State.playing {
        didSet { transition += 1 }
    }
    /// Counts state changes, so scheduled work can tell it is out of date.
    private var transition = 0

    var isVisible: Bool { state != .playing }

    /// Quitting the game again now would interrupt its save.
    var isSaving: Bool { state == .saving }

    init(
        display: GameOverlayDisplaying,
        menuShortcuts: EmulatorMenuShortcutReading,
        suspension: GameSuspending,
        controls: RunningGameControlling? = nil,
        hotKey: GlobalHotKey = ShiftTabHotKeyImpl(),
        homeButton: HomeButtonMonitor = CombinedHomeButtonMonitorImpl(),
        gamepad: GameOverlayGamepadInput = PollingGameOverlayGamepadInputImpl(),
        frontmostApp: FrontmostAppObserver = WorkspaceFrontmostAppObserverImpl(),
        process: GameProcessPausing = SignalGameProcessPausingImpl(),
        keySender: EmulatorKeySending = CGEventKeySenderImpl(),
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        schedule: @escaping Scheduler = { delay, work in
            Task {
                try? await Task.sleep(for: .seconds(delay))
                work()
            }
        },
        quitGame: @escaping @MainActor () -> Void
    ) {
        self.display = display
        self.menuShortcuts = menuShortcuts
        self.hotKey = hotKey
        self.homeButton = homeButton
        self.gamepad = gamepad
        self.frontmostApp = frontmostApp
        self.process = process
        self.suspension = suspension
        self.controls = controls
        self.keySender = keySender
        self.ownPID = ownPID
        self.schedule = schedule
        self.quitGame = quitGame

        hotKey.onPressed = { [weak self] in self?.toggle() }
        homeButton.onPressed = { [weak self] in self?.homeButtonPressed() }
        gamepad.onCommand = { [weak self] in self?.handle($0) }
        frontmostApp.onChange = { [weak self] in self?.frontmostAppChanged() }
        display.onCommand = { [weak self] in self?.handle($0) }
        display.onChoose = { [weak self] in self?.choose($0) }
    }

    // MARK: - Game lifecycle

    func gameDidLaunch(_ game: GameDefinition, pid: Int32) {
        endSession()
        let emulator = EmulatorProviderFactory.knownBackends.first { $0.id == game.emulatorID }?.displayName
        session = GameOverlaySession(
            game: game,
            emulatorName: emulator ?? game.emulatorID,
            pid: pid,
            startedAt: Date()
        )
        frontmostApp.start()
        homeButton.start()
        frontmostAppChanged()
    }

    /// The process is gone: nothing is left to resume, and its PID may
    /// already belong to something else.
    func gameEnded() {
        let ended = session
        let requestedAt = saveRequestedAt
        let wasSaving = isSaving
        closeDisplay()
        endSession()
        guard let ended else { return }
        let isSaved = suspension.gameEnded(ended.game, suspendRequestedAt: requestedAt)
        // After a timeout the user already knows, and quit all the same.
        if wasSaving, !isSaved { onPlaceNotSaved?(ended.game) }
    }

    /// Mamer is quitting: a frozen game would never act on its quit signal.
    func shutdown() {
        if !isSaving { thaw() }
        endSession()
    }

    private func endSession() {
        state = .playing
        saveRequestedAt = nil
        guard session != nil else { return }
        session = nil
        hotKey.unregister()
        homeButton.stop()
        frontmostApp.stop()
    }

    // MARK: - Showing and hiding

    private func toggle() {
        switch state {
        case .playing: open()
        case .open: thaw()
        case .saving: break
        }
    }

    private func open() {
        guard let session, state == .playing else { return }
        let menu = GameOverlayMenu(
            hasEmulatorMenu: menuShortcuts.hasMenu(emulatorID: session.game.emulatorID),
            canSave: saveRequestedAt == nil && suspension.canSuspend(session.game),
            actions: controls?.actions(for: session.game) ?? []
        )
        state = .open(menu)
        display.show(session, menu: menu)
        process.pause(pid: session.pid)
        gamepad.start()
    }

    /// Back to a running game with no overlay, from any state.
    private func thaw() {
        guard let session, state != .playing else { return }
        closeDisplay()
        state = .playing
        process.resume(pid: session.pid)
    }

    private func closeDisplay() {
        guard isVisible else { return }
        state = .playing
        gamepad.stop()
        display.hide()
    }

    // MARK: - Saving and leaving

    private func saveAndLeave() {
        guard let session else { return }
        saveRequestedAt = Date()
        state = .saving
        gamepad.stop()
        display.showNotice(GameOverlayText.saving)
        // A frozen process can neither save nor quit.
        process.resume(pid: session.pid)
        suspension.requestSuspend(session.game, pid: session.pid)
        afterDelay(Self.saveTimeout) { $0.saveTimedOut() }
    }

    /// Still running: hand the game back rather than lose the progress.
    private func saveTimedOut() {
        guard let session else { return }
        suspension.cancelRequest(session.game)
        display.hide()
        state = .playing
        open()
        display.showNotice(GameOverlayText.saveTimedOut)
    }

    // MARK: - The emulator's own menu

    private func openEmulatorMenu() {
        guard let session else { return }
        // Read now, not at launch: the user may have rebound it since.
        guard let shortcut = menuShortcuts.currentShortcut(emulatorID: session.game.emulatorID) else {
            display.showNotice(GameOverlayText.noShortcut(emulator: session.emulatorName))
            return
        }
        guard keySender.requestAccess() else {
            display.showNotice(GameOverlayText.permissionNeeded)
            return
        }
        thaw()
        afterDelay(Self.menuKeyDelay) { $0.keySender.send(shortcut, to: session.pid) }
    }

    /// Runs `work` unless the overlay changed state in the meantime.
    private func afterDelay(_ delay: TimeInterval, _ work: @escaping @MainActor (GameOverlayCoordinator) -> Void) {
        let scheduled = transition
        schedule(delay) { [weak self] in
            guard let self, self.transition == scheduled else { return }
            work(self)
        }
    }

    // MARK: - Input

    private var policy: GameOverlayPolicy? {
        session.map { GameOverlayPolicy(gamePID: $0.pid, ownPID: ownPID) }
    }

    private func homeButtonPressed() {
        guard isVisible || policy?.acceptsHomeButton(frontmostPID: frontmostApp.frontmostPID) == true else { return }
        toggle()
    }

    private func refreshHotKey() {
        guard let policy else { return }
        if policy.claimsHotKey(frontmostPID: frontmostApp.frontmostPID) {
            hotKey.register()
        } else {
            hotKey.unregister()
        }
    }

    private func frontmostAppChanged() {
        if case .open = state, policy?.keepsOverlayOpen(frontmostPID: frontmostApp.frontmostPID) == false {
            thaw()
        }
        refreshHotKey()
    }

    private func choose(_ item: GameOverlayMenu.Item) {
        guard case .open(var menu) = state else { return }
        menu.select(item)
        state = .open(menu)
        handle(.activate)
    }

    private func handle(_ command: GameOverlayCommand) {
        guard case .open(var menu) = state else { return }
        let chosen = menu.handle(command)
        state = .open(menu)
        display.update(menu)
        switch chosen {
        case nil: break
        case .resume: thaw()
        case .emulatorMenu: openEmulatorMenu()
        case .action(let action):
            guard let session else { return }
            thaw()
            controls?.perform(action, on: session.game, pid: session.pid)
        case .saveAndLeave: saveAndLeave()
        case .quit:
            thaw()
            quitGame()
        }
    }
}
