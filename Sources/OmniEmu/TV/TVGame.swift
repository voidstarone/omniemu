import PlayerControl

/// A game played on the TV, which has no window on the Mac.
@MainActor
final class TVGameImpl: PlayerWindowShowing {
    let isInFront = false
    var onFrontChange: (() -> Void)?
    var onQuit: (() -> Void)?
    var states: SavedStateControlling { kept }
    var controls: PlayerControlling { player }
    let overlayHost: (any GameOverlayHostWindow)? = nil
    var onOverlayHostChange: (() -> Void)?
    private let kept: TVGameStates
    private let player: RemotePlayer

    init(_ description: PlayerDescription, send: @escaping (HostMessage) -> Void) {
        kept = TVGameStates(support: description.stateSupport, send: send)
        player = RemotePlayer(description, send: send)
    }

    func receive(_ report: PlayerReport) {
        kept.learn(report)
        if case .devices(let devices) = report { player.devices = devices }
    }

    func show() {}
    func close() {}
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
        case .started, .layer, .devices, .timer, .runHold, .disc, .coins, .failed: break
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
