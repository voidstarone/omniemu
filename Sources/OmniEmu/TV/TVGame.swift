import PlayerControl

/// A game played on the TV. Its window on the Mac shows as much of it as the
/// user wants, usually nothing, and to the rest of OmniEmu it has none.
@MainActor
final class TVGameImpl: PlayerWindowShowing {
    let isInFront = false
    var onFrontChange: (() -> Void)?
    var onQuit: (() -> Void)? {
        get { window.onQuit }
        set { window.onQuit = newValue }
    }
    /// The TV's menu loads one without the question the window asks.
    var states: SavedStateControlling { kept }
    var controls: PlayerControlling { window.controls }
    var macView: MacViewChoosing? { window.macView }
    let overlayHost: (any GameOverlayHostWindow)? = nil
    var onOverlayHostChange: (() -> Void)?
    private let kept: TVGameStates
    private let window: PlayerWindowShowing

    init(_ description: PlayerDescription, window: PlayerWindowShowing, send: @escaping (HostMessage) -> Void) {
        kept = TVGameStates(support: description.stateSupport, send: send)
        self.window = window
    }

    func receive(_ report: PlayerReport) {
        kept.learn(report)
        window.receive(report)
    }

    func show() { window.show() }
    func close() { window.close() }
}

/// Its save states. The TV holds the game while its menu is open, so
/// nothing here does.
@MainActor
private final class TVGameStates: SavedStateControlling {
    private(set) var savedStates: [SavedState] = []
    private(set) var hasQuickState = false
    private(set) var canUseStates: Bool
    private let send: (HostMessage) -> Void

    init(support: StateSupport, send: @escaping (HostMessage) -> Void) {
        canUseStates = support != .never
        self.send = send
    }

    func learn(_ report: PlayerReport) {
        switch report {
        case .states(let states, let hasQuickState):
            savedStates = states
            self.hasQuickState = hasQuickState
        case .canUseStates(let can): canUseStates = can
        case .started, .layer, .devices, .timer, .runHold, .disc, .vibration, .coins, .failed: break
        }
    }

    func saveState() { send(.keepState) }

    func load(_ save: GameSave) {
        switch save {
        case .kept(let state): send(.loadState(state.file.lastPathComponent))
        case .quick: send(.loadQuickState)
        }
    }
}
