import AppKit
import LibretroPlayerLib
import PlayerControl

/// Runs the session in step with its clock and connects it to the
/// screen, the speakers, the pads and OmniEmu.
@MainActor
final class GamePlayer: NSObject {
    /// Saves are also written while playing, so a crash costs little.
    private static let batterySaveInterval: TimeInterval = 5

    private let screen: GameScreen
    private let host: PlayerHostReporting
    /// The player or the core asked to end the game.
    var onQuit: (() -> Void)?

    private let session: LibretroSession
    private let audio: AudioOutput
    private let devices: DeviceInput
    /// Nil for games played without guns.
    private let guns: GunInput?
    private let options: PlayerOptions
    private let settings: PlayerSettings
    private let states: StateKeeper
    private var gunAdapter: any GunAdapting
    private var commands: PlayerCommandReceiver?
    private let makeCommands: CommandReceiving
    private var coinButton = CoinButton()
    private var coins: CoinInserter
    private let clock: FrameClock
    private let seat: PlayerSeat
    /// The other player of a linked game; it does what happens here too.
    private let follower: PlayerFollowing?
    private var lastBatterySave: TimeInterval = 0
    /// The last player with something to play with, as far as noticed.
    private var lastPlayer: Int

    /// Waits for the window, which has to be there to show it.
    private var hint: String?

    private var isPaused = false
    /// While a menu is open.
    private var isHeld = false
    private var usesGuns: Bool { options.usesGuns }

    typealias CommandReceiving = @MainActor (@escaping (PlayerCommand) -> Void) -> PlayerCommandReceiver

    init(
        session: LibretroSession, options: PlayerOptions, settings: PlayerSettings, states: StateKeeper,
        screen: GameScreen, host: PlayerHostReporting, audio: AudioOutput, devices: DeviceInput, guns: GunInput?,
        clock: FrameClock, follower: PlayerFollowing? = nil,
        makeCommands: @escaping CommandReceiving
    ) {
        self.makeCommands = makeCommands
        self.clock = clock
        self.follower = follower
        seat = options.seat
        self.session = session
        self.options = options
        self.settings = settings
        gunAdapter = options.gunKind.makeAdapter()
        self.states = states
        self.screen = screen
        self.host = host
        self.audio = audio
        self.devices = devices
        lastPlayer = devices.lastPlayer
        self.guns = guns
        coins = CoinInserter(coins: options.coins, bootDelay: options.coinDelay)
        hint = options.keyboard.leavesPlayerKeys ? nil : String(localized: "Control + Option shows the controls")
        super.init()
        screen.filter = filter
        states.onMessage = { [weak self] in self?.screen.flash($0) }
        states.onChange = { [weak self] in self?.reportStates() }
        devices.onChange = { [weak self] in
            self?.reportDevices()
            self?.noticeNewPlayer()
        }
        follower?.onReport = { if case .layer = $0 { host.report($0) } }
    }

    func start() {
        commands = makeCommands { [weak self] in self?.perform($0) }
        host.report(.started(PlayerDescription(
            title: options.title, usesGuns: usesGuns, keyboard: options.keyboard,
            stateSupport: options.stateSupport, isLinked: options.linked != nil,
            filters: PictureFilter.allCases.filter { $0.drawn(withGuns: usesGuns) == $0 }, filter: filter, volume: volume,
            speed: options.speedControl == nil ? nil : settings.speed
        )))
        host.report(.layer(screen.sharedLayer))
        reportStates()
        reportDevices()
        audio.start()
        audio.volume = settings.volume
        clock.start(framesPerSecond: { [session] in session.framesPerSecond }) { [weak self] in
            self?.refresh(frames: $0, speed: $1)
        }
    }

    /// Ends the game and writes its save.
    func stop() throws {
        clock.stop()
        audio.stop()
        defer { follower?.stop() }
        try session.close()
    }

    private func refresh(frames: Int, speed: Double) {
        // Also while paused, for the menu that hands them out.
        devices.refresh()
        if isPaused || isHeld {
            // Still drawn, to show another filter or window size at once.
            showPicture()
            return
        }
        guard frames > 0 else { return }
        // First, so that both run at the same time.
        follower?.send(.run(frames: frames, speed: speed))
        for _ in 0 ..< frames {
            updateInput()
            let samples = session.runFrame()
            states.resumeIfNeeded()
            audio.pipeline.write(samples, inputRate: session.sampleRate * speed)
        }
        showPicture()
        saveBatteryIfDue(now: CACurrentMediaTime())
        if session.wantsToQuit { onQuit?() }
    }

    private func showPicture() {
        if let picture = session.hardwareFrame {
            screen.show(picture, aspectRatio: session.aspectRatio)
        } else {
            screen.show(session.frame, aspectRatio: session.aspectRatio)
        }
    }

    // MARK: - Commands from OmniEmu

    private func perform(_ command: PlayerCommand) {
        // The place is only left once it is saved here.
        if command != .suspend { follower?.send(.command(command)) }
        switch command {
        case .saveState: states.saveQuickState()
        case .loadState: states.loadQuickState()
        case .reset: session.reset()
        case .suspend:
            guard states.suspend() else { return }
            follower?.send(.command(.suspend))
            onQuit?()
        }
    }

    // MARK: - What the other player of a linked game did

    /// `run` is for the clock.
    func follow(_ message: SeatMessage) {
        switch message {
        case .run: break
        case .command(let command): perform(command)
        case .keepState(let date): states.keepState(from: date)
        case .loadState(let name): states.loadState(named: name)
        case .deleteState(let name): states.deleteState(named: name)
        case .volume(let volume): self.volume = volume
        case .filter(let filter):
            self.filter = filter
            showPicture()
        case .host(let message): receive(message)
        }
    }

    // MARK: - What OmniEmu's window says

    func receive(_ message: HostMessage) {
        switch message {
        case .view(let viewport):
            screen.resize(to: viewport)
            clock.move(to: viewport.display)
            follower?.send(.host(message))
            showHint()
        case .input(let input):
            screen.take(input)
            follower?.send(.host(message))
        case .mouseMoved(let x, let y):
            screen.moveMouse(x: x, y: y)
            follower?.send(.host(message))
        case .oneMouseMoved(let mouse, let x, let y):
            screen.move(mouse, x: x, y: y)
            follower?.send(.host(message))
        case .assignMouse(let mouse, let player):
            devices.assign(mouse: mouse, to: player)
            follower?.send(.host(message))
        case .assign(let device, let player):
            devices.assign(device, to: player)
            follower?.send(.host(message))
        case .paused(let isPaused): self.isPaused = isPaused
        case .held(let isHeld):
            self.isHeld = isHeld
            if isHeld, options.stateSupport == .whilePlaying { host.report(.canUseStates(states.canSaveNow)) }
        case .filter(let filter): self.filter = filter
        case .volume(let volume): self.volume = volume
        case .speed(let speed): change(to: speed)
        case .keepState: keepState()
        case .loadState(let name): load(name)
        case .deleteState(let name): delete(name)
        case .loadQuickState:
            perform(.loadState)
            isPaused = false
        case .reset:
            perform(.reset)
            isPaused = false
        case .quit: onQuit?()
        }
    }

    /// Says once how to get to the controls, where nothing else would: a
    /// computer's game has the mouse and all the keys that bring them up.
    private func showHint() {
        guard let hint else { return }
        self.hint = nil
        screen.flash(hint, for: .seconds(6))
    }

    private func reportStates() { host.report(.states(states.saved, hasQuickState: states.hasQuickState)) }

    /// Says why somebody who just got a device cannot play.
    private func noticeNewPlayer() {
        defer { lastPlayer = devices.lastPlayer }
        guard let multitaps = options.multitaps, devices.lastPlayer > max(lastPlayer, multitaps.lastPlace) else { return }
        screen.flash(multitaps.isOff
            ? String(localized: "The multitap is off for this game")
            : String(localized: "Start the game again to plug in the multitap"))
    }

    private func reportDevices() { host.report(.devices(devices.devices)) }

    private var filter: PictureFilter {
        get { settings.filter.drawn(withGuns: usesGuns) }
        set {
            settings.filter = newValue
            screen.filter = filter
            follower?.send(.filter(newValue))
        }
    }

    private var volume: Float {
        get { settings.volume }
        set {
            settings.volume = newValue
            audio.volume = newValue
            follower?.send(.volume(newValue))
        }
    }

    private func change(to speed: ComputerSpeed) {
        guard let control = options.speedControl else { return }
        settings.speed = speed
        session.change(coreOptions: control.coreOptions(for: speed))
    }

    private func keepState() {
        let date = states.keepState()
        follower?.send(.keepState(date))
    }

    private func load(_ name: String) {
        states.loadState(named: name)
        follower?.send(.loadState(name))
        isPaused = false
    }

    private func delete(_ name: String) {
        states.deleteState(named: name)
        follower?.send(.deleteState(name))
    }

    // MARK: - Input

    private func updateInput() {
        let held = screen.nextFrameInput()
        if options.keyboard == .computer { session.computer = ComputerInput(held) }
        var players = seat.own(of: devices.players(
            held: usesGuns ? held.withoutMouse : held, sticksAreDpad: !session.usesAnalog
        ))
        if players.isEmpty { players.append(PlayerInput()) }
        var pads = players.map(\.buttons)
        var analogs = players.map(\.analog)
        if let guns {
            let aimed = seat.own(of: guns.states()).map(seat.aimed)
            var current = aimed.isEmpty ? [screen.mouseGun] : aimed
            if let target = screen.coinTarget, coinButton.isShot(by: &current[0], at: target) { coins.insert() }
            let picture = screen.picturePlacement(aspectRatio: session.aspectRatio)
            var input = ControllerInput(
                guns: current.map { $0.aimed(at: picture) }, pads: pads, analogs: analogs
            )
            gunAdapter.adapt(&input)
            session.guns = input.guns
            pads = input.pads
            analogs = input.analogs
        }
        let isCoinFalling = coins.isPressed(after: 1 / session.framesPerSecond)
        if isCoinFalling { pads[0][.select] = true }
        screen.isCoinButtonLit = isCoinFalling
        session.joypads = pads
        session.analogs = analogs
    }

    private func saveBatteryIfDue(now: TimeInterval) {
        guard now - lastBatterySave >= Self.batterySaveInterval else { return }
        lastBatterySave = now
        do {
            try session.saveBattery()
        } catch {
            NSLog("OmniEmuPlayer: cannot write the save: %@", error.localizedDescription)
        }
    }
}
