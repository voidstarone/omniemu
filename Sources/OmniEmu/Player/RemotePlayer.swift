import PlayerControl

/// The game in the player's process, for the controls in its window.
@MainActor
final class RemotePlayer: PlayerControlling, MacViewChoosing {
    let filters: [PictureFilter]
    var onChange: (() -> Void)?
    var onQuit: (() -> Void)?
    /// Called with every picture while the timer runs, so apart from
    /// `onChange`.
    var onTimerChange: ((RunTimer) -> Void)?
    private(set) var runTimer = RunTimer()
    let discs: [Int]
    private(set) var disc: Int?
    var forwardsFilms: Bool? {
        didSet {
            if let forwardsFilms { send(.forwardFilms(forwardsFilms)) }
            onChange?()
        }
    }
    var sharesTimer: Bool? {
        didSet {
            if let sharesTimer { send(.shareTimer(sharesTimer)) }
        }
    }
    let runHolds: [RunHold]
    var chosenRunHolds: Set<RunHold> {
        didSet {
            send(.runHolds(chosenRunHolds))
            onChange?()
        }
    }
    /// What the player noticed in the game.
    private var noticedHold: RunHold?
    var currentRunHold: RunHold? {
        isPaused && chosenRunHolds.contains(.emulatorPause) ? .emulatorPause : noticedHold
    }
    private(set) var savedStates: [SavedState] = []
    private(set) var hasQuickState = false
    private(set) var canUseStates: Bool
    var devices = PlayerDevices()
    var isInputBlocked = false {
        didSet { if isInputBlocked != oldValue { onChange?() } }
    }
    var onAllowInput: (() -> Void)?
    /// Asks the user whether to go back to a state.
    var onAskToLoad: ((GameSave, _ answer: @escaping @MainActor (Bool) -> Void) -> Void)?
    private let stateSupport: StateSupport
    private let send: (HostMessage) -> Void

    var isPaused = false {
        didSet {
            send(.paused(isPaused))
            onChange?()
        }
    }
    var isHeld = false {
        didSet { holdChanged() }
    }
    /// Apart from `isHeld`, which the menu the question came from ends.
    private var isAsking = false {
        didSet { holdChanged() }
    }
    var filter: PictureFilter {
        didSet { send(.filter(filter)) }
    }
    var volume: Float {
        didSet {
            send(.volume(volume))
            onChange?()
        }
    }

    var speed: ComputerSpeed? {
        didSet {
            if let speed { send(.speed(speed)) }
        }
    }

    var screens: ScreensChoice? {
        didSet {
            guard let screens else { return }
            send(.screens(screens.screens))
            onMacViewChange?()
        }
    }

    // MARK: - Beside a TV

    /// The window shows the same as the TV, unless it has a screen of its own.
    var isDuplicated = false {
        didSet {
            guard isDuplicated != oldValue else { return }
            send(.duplicate(isDuplicated))
            onMacViewChange?()
        }
    }
    var onMacViewChange: (() -> Void)?

    var macViews: [MacView] { [.nothing, .duplicate] + (screens?.canBeApart == true ? [.touchScreen] : []) }

    var macView: MacView {
        get { screens?.screens == .apart ? .touchScreen : isDuplicated ? .duplicate : .nothing }
        set {
            guard newValue != .touchScreen else {
                screens?.screens = .apart
                return
            }
            isDuplicated = newValue == .duplicate
            // The TV gets both back.
            if screens?.screens == .apart { screens?.screens = .sideBySide }
        }
    }

    // MARK: - More of the game

    var performance: PerformanceChoice? {
        didSet {
            if let performance { send(.performance(performance.preset)) }
        }
    }

    var forceFeedback: ForceFeedback? {
        didSet {
            if let forceFeedback { send(.forceFeedback(forceFeedback)) }
        }
    }

    private var knownVibration: ForceFeedback?

    var vibration: ForceFeedback? {
        get { knownVibration }
        set {
            knownVibration = newValue
            if let newValue { send(.vibration(newValue)) }
        }
    }

    init(_ description: PlayerDescription, send: @escaping (HostMessage) -> Void) {
        filters = description.filters
        filter = description.filter
        volume = description.volume
        speed = description.speed
        screens = description.screens
        discs = description.discs
        disc = description.disc
        performance = description.performance
        forceFeedback = description.forceFeedback
        forwardsFilms = description.forwardsFilms
        sharesTimer = description.sharesTimer
        runHolds = description.runHolds
        chosenRunHolds = description.chosenRunHolds
        stateSupport = description.stateSupport
        canUseStates = description.stateSupport != .never
        self.send = send
    }

    private func holdChanged() {
        let isHeld = isHeld || isAsking
        // The game goes on, and with it what was known of it. A shortcut
        // must not fail for what was true when a menu was last open.
        if !isHeld { canUseStates = stateSupport != .never }
        send(.held(isHeld))
    }

    func keep(_ states: [SavedState], hasQuickState: Bool) {
        savedStates = states
        self.hasQuickState = hasQuickState
    }

    /// The answer to a menu that opened; it may come after that has closed.
    func learn(canUseStates: Bool) {
        guard isHeld, canUseStates != self.canUseStates else { return }
        self.canUseStates = canUseStates
        onChange?()
    }

    func learn(_ timer: RunTimer) {
        runTimer = timer
        onTimerChange?(timer)
    }

    func learn(vibration: ForceFeedback) {
        knownVibration = vibration
        onChange?()
    }

    func learn(disc: Int) {
        self.disc = disc
        onChange?()
    }

    func learn(_ hold: RunHold?) {
        noticedHold = hold
        onChange?()
    }

    /// The player answers with what the timer says then.
    func runTimer(_ isRunning: Bool) { send(.runTimer(isRunning)) }

    func resetRunTimer() { send(.resetTimer) }

    /// The player answers once the disc is in.
    func insert(disc: Int) { send(.insertDisc(disc)) }

    func saveState() { send(.keepState) }

    func load(_ save: GameSave) {
        switch save {
        case .kept(let state): send(.loadState(state.file.lastPathComponent))
        case .quick: send(.loadQuickState)
        }
        isPaused = false
    }

    func askToLoad(_ save: GameSave) {
        guard !isAsking, let onAskToLoad else { return }
        isAsking = true
        onAskToLoad(save) { [weak self] isWanted in
            self?.isAsking = false
            if isWanted { self?.load(save) }
        }
    }

    func delete(_ state: SavedState) { send(.deleteState(state.file.lastPathComponent)) }

    func reset() {
        send(.reset)
        isPaused = false
    }

    /// The player answers with what everyone has then.
    func assign(_ device: InputDevice?, to player: Int) { send(.assign(device, player: player)) }

    func assign(mouse: MouseID?, to player: Int) { send(.assignMouse(mouse, player: player)) }

    func allowInput() { onAllowInput?() }

    func quit() { onQuit?() }
}
