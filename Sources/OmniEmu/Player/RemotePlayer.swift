import PlayerControl

/// The game in the player's process, for the controls in its window.
@MainActor
final class RemotePlayer: PlayerControlling {
    let filters: [PictureFilter]
    var onChange: (() -> Void)?
    var onQuit: (() -> Void)?
    private(set) var savedStates: [SavedState] = []
    private(set) var hasQuickState = false
    private(set) var canUseStates: Bool
    var devices = PlayerDevices()
    var isInputBlocked = false {
        didSet { if isInputBlocked != oldValue { onChange?() } }
    }
    var onAllowInput: (() -> Void)?
    private let stateSupport: StateSupport
    private let send: (HostMessage) -> Void

    var isPaused = false {
        didSet {
            send(.paused(isPaused))
            onChange?()
        }
    }
    var isHeld = false {
        didSet {
            // The game goes on, and with it what was known of it. A shortcut
            // must not fail for what was true when a menu was last open.
            if !isHeld { canUseStates = stateSupport != .never }
            send(.held(isHeld))
        }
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

    init(_ description: PlayerDescription, send: @escaping (HostMessage) -> Void) {
        filters = description.filters
        filter = description.filter
        volume = description.volume
        speed = description.speed
        stateSupport = description.stateSupport
        canUseStates = description.stateSupport != .never
        self.send = send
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

    func saveState() { send(.keepState) }

    func load(_ state: SavedState) {
        send(.loadState(state.file.lastPathComponent))
        isPaused = false
    }

    func delete(_ state: SavedState) { send(.deleteState(state.file.lastPathComponent)) }

    func loadQuickState() {
        send(.loadQuickState)
        isPaused = false
    }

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
