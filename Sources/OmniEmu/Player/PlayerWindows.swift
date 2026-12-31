import Clocks
import AppKit
import PlayerControl

/// Finds the save states of a game in the built-in player.
@MainActor
protocol PlayerStatesFinding: AnyObject {
    /// Nil while it does not run.
    func states(ofProcess pid: Int32) -> SavedStateControlling?
}

/// Finds what can be changed in a game in the built-in player.
@MainActor
protocol PlayerControlsFinding: AnyObject {
    /// Nil while it does not run.
    func controls(ofProcess pid: Int32) -> PlayerControlling?
}

/// The windows of games in the built-in player, which runs them in a process
/// of its own.
@MainActor
protocol PlayerWindowHosting: GameOverlayPlacing, PlayerStatesFinding, PlayerControlsFinding, PlayerTelling, MacViewFinding {
    /// The next game starts from cabinet mode and covers the screen.
    var isInCabinet: Bool { get set }
    /// The next game is played on the TV.
    var isOnTV: Bool { get set }
    /// The process of the game whose window the user is in.
    var frontGamePID: Int32? { get }
    /// Called when that changes.
    var onFrontGameChange: (() -> Void)? { get set }
    /// A game could not start, for the reason given.
    var onLaunchFailed: ((_ title: String, _ reason: String) -> Void)? { get set }
    /// The players of the running game have put this many coins in so far.
    var onCoins: ((Int) -> Void)? { get set }
    /// The user asked the game to quit, from its window or its menu.
    var onQuitAsked: (() -> Void)? { get set }
    func hostsGame(ofProcess pid: Int32) -> Bool
    func gameStarted(pid: Int32, connection: PlayerConnecting)
    func gameEnded(pid: Int32)
    /// Nothing happens while no game runs.
    func tellGame(_ message: HostMessage)
}

/// One game's window.
@MainActor
protocol PlayerWindowShowing: AnyObject {
    var isInFront: Bool { get }
    var onFrontChange: (() -> Void)? { get set }
    var onQuit: (() -> Void)? { get set }
    var states: SavedStateControlling { get }
    var controls: PlayerControlling { get }
    /// Nil for a game that is not on the TV.
    var macView: MacViewChoosing? { get }
    /// What the in-game overlay covers; nil where that is the whole screen.
    var overlayHost: (any GameOverlayHostWindow)? { get }
    /// Called when that changes, or when the window moves, changes size,
    /// comes to the front, or goes into the Dock or back.
    var onOverlayHostChange: (() -> Void)? { get set }
    func receive(_ report: PlayerReport)
    func show()
    func close()
}

@MainActor
final class PlayerWindowsImpl: PlayerWindowHosting {
    typealias WindowMaker = (PlayerDescription, PlayerWindowStyle, @escaping (HostMessage) -> Void) -> PlayerWindowShowing

    /// How long a game gets to save and end before the user may cut it off
    /// by quitting again.
    static let timeToSave: TimeInterval = 5

    private struct Game {
        let pid: Int32
        let connection: PlayerConnecting
        let isInCabinet: Bool
        let isOnTV: Bool
        var window: PlayerWindowShowing?
        var quitAskedAt: Date?
    }

    var isInCabinet = false
    var isOnTV = false
    var onFrontGameChange: (() -> Void)?
    var onLaunchFailed: ((String, String) -> Void)?
    var onCoins: ((Int) -> Void)?
    var onQuitAsked: (() -> Void)?
    var onOverlayPlaceChange: (() -> Void)?
    private var game: Game?
    private let makeWindow: WindowMaker
    private let forceQuit: (Int32) -> Void
    private let clock: DateClock

    init(makeWindow: @escaping WindowMaker, forceQuit: @escaping (Int32) -> Void, clock: DateClock) {
        self.makeWindow = makeWindow
        self.forceQuit = forceQuit
        self.clock = clock
    }

    var frontGamePID: Int32? { game?.window?.isInFront == true ? game?.pid : nil }

    func hostsGame(ofProcess pid: Int32) -> Bool { game?.pid == pid }

    func states(ofProcess pid: Int32) -> SavedStateControlling? { game?.pid == pid ? game?.window?.states : nil }

    func controls(ofProcess pid: Int32) -> PlayerControlling? { game?.pid == pid ? game?.window?.controls : nil }

    var macViewOfTVGame: MacViewChoosing? { game?.window?.macView }

    func tell(_ message: HostMessage, toProcess pid: Int32) {
        if game?.pid == pid { game?.connection.send(message) }
    }

    func tellGame(_ message: HostMessage) { game?.connection.send(message) }

    func overlayPlace(forGame pid: Int32) -> GameOverlayPlace? {
        guard let game, game.pid == pid else { return nil }
        return game.window?.overlayHost.map(GameOverlayPlace.window)
    }

    func gameStarted(pid: Int32, connection: PlayerConnecting) {
        game = Game(pid: pid, connection: connection, isInCabinet: isInCabinet, isOnTV: isOnTV)
        connection.listen { [weak self] in self?.receive($0, from: pid) }
    }

    func gameEnded(pid: Int32) {
        guard let ended = game, ended.pid == pid else { return }
        game = nil
        ended.window?.close()
    }

    private func receive(_ report: PlayerReport, from pid: Int32) {
        if case .failed(let title, let reason) = report {
            onLaunchFailed?(title, reason)
            return
        }
        guard let game, game.pid == pid else { return }
        switch report {
        case .started(let description): open(description, for: game)
        case .coins(let coins): onCoins?(coins)
        default: game.window?.receive(report)
        }
    }

    private func open(_ description: PlayerDescription, for game: Game) {
        guard game.window == nil else { return }
        let send: (HostMessage) -> Void = { [connection = game.connection] in connection.send($0) }
        let window = if !game.isOnTV {
            makeWindow(description, PlayerWindowStyle(for: description, isInCabinet: game.isInCabinet), send)
        } else {
            TVGameImpl(description, window: makeWindow(description, .besideTV, send), send: send) as PlayerWindowShowing
        }
        window.onFrontChange = { [weak self] in self?.onFrontGameChange?() }
        window.onQuit = { [weak self] in self?.quit(pid: game.pid) }
        window.onOverlayHostChange = { [weak self] in self?.onOverlayPlaceChange?() }
        self.game?.window = window
        window.show()
    }

    private func quit(pid: Int32) {
        guard let game, game.pid == pid else { return }
        if let askedAt = game.quitAskedAt {
            if clock.now.timeIntervalSince(askedAt) >= Self.timeToSave { forceQuit(pid) }
        } else {
            self.game?.quitAskedAt = clock.now
            game.connection.send(.quit)
        }
        onQuitAsked?()
    }
}

/// Lets a game in OmniEmu's window pass for an app of its own, as games in
/// other emulators are.
@MainActor
final class GameWindowFrontmostAppObserverImpl: FrontmostAppObserver {
    private let apps: FrontmostAppObserver
    private let windows: PlayerWindowHosting
    private let ownPID: Int32

    init(apps: FrontmostAppObserver, windows: PlayerWindowHosting, ownPID: Int32) {
        self.apps = apps
        self.windows = windows
        self.ownPID = ownPID
    }

    var onChange: (() -> Void)?

    var frontmostPID: Int32? {
        let pid = apps.frontmostPID
        return pid == ownPID ? windows.frontGamePID ?? pid : pid
    }

    func start() {
        apps.onChange = { [weak self] in self?.onChange?() }
        windows.onFrontGameChange = { [weak self] in self?.onChange?() }
        apps.start()
    }

    func stop() {
        windows.onFrontGameChange = nil
        apps.stop()
    }
}
