import AppKit
import LibretroPlayerLib
import PlayerControl

/// Runs the session in step with the display and connects it to the
/// screen, the speakers and the pads.
@MainActor
final class GamePlayer: NSObject, PlayerControlling {
    /// Saves are also written while playing, so a crash costs little.
    private static let batterySaveInterval: TimeInterval = 5

    let view: GameView
    /// The player or the core asked to end the game.
    var onQuit: (() -> Void)?

    private let session: LibretroSession
    private let audio: AudioOutput
    private let gamepads: GamepadInput
    /// Nil for games played without guns.
    private let guns: GunInput?
    private let options: PlayerOptions
    private let settings: PlayerSettings
    private let states: StateKeeper
    private var gunAdapter: any GunAdapting
    private var commands: PlayerCommandReceiver?
    private let makeCommands: CommandReceiving
    private var pacer: FramePacer
    private var coins: CoinInserter
    private var displayLink: CADisplayLink?
    private var lastBatterySave: TimeInterval = 0

    var onChange: (() -> Void)?
    var isPaused = false {
        didSet { onChange?() }
    }
    var isHeld = false
    var usesGuns: Bool { options.usesGuns }

    typealias CommandReceiving = @MainActor (@escaping (PlayerCommand) -> Void) -> PlayerCommandReceiver

    init(
        session: LibretroSession, options: PlayerOptions, settings: PlayerSettings, states: StateKeeper,
        view: GameView, audio: AudioOutput, gamepads: GamepadInput, guns: GunInput?,
        makeCommands: @escaping CommandReceiving
    ) {
        self.makeCommands = makeCommands
        self.session = session
        self.options = options
        self.settings = settings
        gunAdapter = options.gunKind.makeAdapter()
        self.states = states
        self.view = view
        self.audio = audio
        self.gamepads = gamepads
        self.guns = guns
        coins = CoinInserter(coins: options.coins)
        pacer = FramePacer(framesPerSecond: session.framesPerSecond)
        super.init()
        view.showsPointer = options.usesGuns
        view.onQuit = { [weak self] in self?.onQuit?() }
        view.filter = filter
        states.onMessage = { [weak self] in self?.view.flash($0) }
    }

    func start() {
        commands = makeCommands { [weak self] in self?.perform($0) }
        audio.start()
        audio.volume = settings.volume
        let link = view.displayLink(target: self, selector: #selector(refresh(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Ends the game and writes its save.
    func stop() throws {
        displayLink?.invalidate()
        displayLink = nil
        audio.stop()
        try session.close()
    }

    @objc private func refresh(_ link: CADisplayLink) {
        pacer.framesPerSecond = session.framesPerSecond
        let frames = pacer.framesToRun(at: link.timestamp, refreshInterval: link.duration)
        if isPaused || isHeld {
            // Still drawn, to show another filter or window size at once.
            showPicture()
            return
        }
        guard frames > 0 else { return }
        for _ in 0 ..< frames {
            updateInput()
            let samples = session.runFrame()
            states.resumeIfNeeded()
            audio.pipeline.write(samples, inputRate: session.sampleRate * pacer.speed)
        }
        showPicture()
        saveBatteryIfDue(now: link.timestamp)
        if session.wantsToQuit { onQuit?() }
    }

    private func showPicture() {
        if let picture = session.hardwareFrame {
            view.show(picture, aspectRatio: session.aspectRatio)
        } else {
            view.show(session.frame, aspectRatio: session.aspectRatio)
        }
    }

    // MARK: - Commands from Mamer

    private func perform(_ command: PlayerCommand) {
        switch command {
        case .saveState: states.saveQuickState()
        case .loadState: states.loadQuickState()
        case .reset: session.reset()
        case .suspend: if states.suspend() { onQuit?() }
        }
    }

    // MARK: - Commands from the control bar

    var filters: [PictureFilter] {
        PictureFilter.allCases.filter { $0.drawn(withGuns: usesGuns) == $0 }
    }

    var filter: PictureFilter {
        get { settings.filter.drawn(withGuns: usesGuns) }
        set {
            settings.filter = newValue
            view.filter = filter
        }
    }

    var volume: Float {
        get { settings.volume }
        set {
            settings.volume = newValue
            audio.volume = newValue
            onChange?()
        }
    }

    var savedStates: [SavedState] { states.saved }
    var hasQuickState: Bool { states.hasQuickState }

    func saveState() { states.keepState() }
    func load(_ state: SavedState) {
        states.load(state)
        isPaused = false
    }

    func delete(_ state: SavedState) { states.delete(state) }

    func loadQuickState() {
        states.loadQuickState()
        isPaused = false
    }

    func reset() {
        session.reset()
        isPaused = false
    }

    func quit() { onQuit?() }

    // MARK: - Input

    /// The keyboard plays alongside the first pad.
    private func updateInput() {
        let connected = gamepads.states(sticksAreDpad: !session.usesAnalog)
        var pads = connected.map(\.buttons)
        var analogs = connected.map(\.analog)
        if pads.isEmpty {
            pads.append(JoypadState())
            analogs.append(AnalogState())
        }
        pads[0] = pads[0].union(view.keyboard)
        analogs[0].push(with: view.keyboard)
        if let guns {
            let aimed = guns.states()
            let current = aimed.isEmpty ? [view.mouseGun] : aimed
            let size = view.bounds.size
            let extent = PictureFit.extent(aspectRatio: session.aspectRatio, width: size.width, height: size.height)
            var input = ControllerInput(
                guns: current.map { $0.aimed(atPictureCovering: extent) }, pads: pads, analogs: analogs
            )
            gunAdapter.adapt(&input)
            session.guns = input.guns
            pads = input.pads
            analogs = input.analogs
        }
        if coins.isPressed(after: 1 / session.framesPerSecond) { pads[0][.select] = true }
        session.joypads = pads
        session.analogs = analogs
    }

    private func saveBatteryIfDue(now: TimeInterval) {
        guard now - lastBatterySave >= Self.batterySaveInterval else { return }
        lastBatterySave = now
        do {
            try session.saveBattery()
        } catch {
            NSLog("MamerPlayer: cannot write the save: %@", error.localizedDescription)
        }
    }
}
