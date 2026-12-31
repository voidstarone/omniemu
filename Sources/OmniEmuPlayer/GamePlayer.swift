import Clocks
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
    /// In OmniEmu's window while the TV has the game; nil for a game that is
    /// not on the TV.
    private let windowScreen: GameScreen?
    /// That window is to show the same as the TV, unless the screens are apart.
    private var wantsDuplicate = false
    private var screens: ScreensChoice?
    private let host: PlayerHostReporting
    /// The player or the core asked to end the game.
    var onQuit: (() -> Void)?

    private let session: LibretroSession
    private let audio: SoundPlaying
    private let devices: DeviceInput
    /// For the Mac's pads, which may play something elsewhere.
    private let padGate: PadGating
    /// Nil for games played without guns.
    private let guns: GunReading?
    private let options: PlayerOptions
    private let settings: PlayerSettings
    private let states: StateKeeper
    private let runClock: RunClock
    private let runWatch: RunWatch
    private let fastForward: FastForward
    /// Nil for a game on one disc.
    private let discs: DiscChanger?
    /// What OmniEmu was told last.
    private var reportedTimer: RunTimer?
    private var reportedHold: RunHold?
    private var gunAdapter: any GunAdapting
    private var commands: PlayerCommandReceiver?
    private let makeCommands: CommandReceiving
    private var wasTriggerHeld = false
    private var coins: CoinSlots
    private let coinPrinter: CoinPanelPrinting
    private var coinMeter = CoinMeter()
    /// What the other player of a linked game put in.
    private var followerCoins = 0
    private let clock: FrameClock
    private let seat: PlayerSeat
    /// The other player of a linked game; it does what happens here too.
    private let follower: PlayerFollowing?
    private var lastBatterySave: TimeInterval = 0
    private let uptime: UptimeClock
    /// The last player with something to play with, as far as noticed.
    private var lastPlayer: Int

    /// Waits for the window, which has to be there to show it.
    private var hint: String?

    private var isPaused = false
    /// While a menu is open.
    private var isHeld = false
    /// The same by the window beside the TV, each of which has menus.
    private var isHeldByWindow = false
    private var usesGuns: Bool { options.usesGuns }
    /// The settings, which are needed every frame.
    private var forceMixer: ForceMixer
    /// OmniEmu knows that the game shakes pads.
    private var hasReportedShakes = false
    /// The preset the core was started with.
    private let startPreset: PerformancePreset

    typealias CommandReceiving = @MainActor (@escaping (PlayerCommand) -> Void) -> PlayerCommandReceiver

    init(
        session: LibretroSession, options: PlayerOptions, settings: PlayerSettings, states: StateKeeper, runClock: RunClock, runWatch: RunWatch,
        fastForward: FastForward, discs: DiscChanger?, screen: GameScreen, windowScreen: GameScreen? = nil, screens: ScreensChoice? = nil, host: PlayerHostReporting, audio: SoundPlaying, devices: DeviceInput, padGate: PadGating, guns: GunReading?,
        clock: FrameClock, coinPrinter: CoinPanelPrinting, follower: PlayerFollowing? = nil,
        uptime: UptimeClock, makeCommands: @escaping CommandReceiving
    ) {
        self.uptime = uptime
        self.makeCommands = makeCommands
        self.clock = clock
        self.coinPrinter = coinPrinter
        self.follower = follower
        seat = options.seat
        self.session = session
        self.options = options
        self.settings = settings
        startPreset = settings.performance
        forceMixer = ForceMixer(forceFeedback: settings.forceFeedback, vibration: settings.vibration)
        gunAdapter = options.gunKind.makeAdapter()
        self.states = states
        self.runClock = runClock
        self.runWatch = runWatch
        self.fastForward = fastForward
        self.discs = discs
        runWatch.looksForFilms = settings.forwardsFilms && runWatch.noticed.contains(.film)
        self.screen = screen
        self.windowScreen = windowScreen
        self.screens = screens
        self.host = host
        self.audio = audio
        self.devices = devices
        lastPlayer = devices.lastPlayer
        self.guns = guns
        self.padGate = padGate
        coins = CoinSlots(coins: options.coins, bootDelay: options.coinDelay)
        hint = options.keyboard.leavesPlayerKeys ? nil : String(localized: "Control + Option shows the controls")
        super.init()
        screen.filter = filter
        arrange()
        states.onMessage = { [weak self] in self?.screen.flash($0) }
        discs?.onChange = { [weak self] in self?.discChanged(to: $0) }
        discs?.onFailure = { [weak self] in self?.screen.flash(String(localized: "Could not read disc \($0)")) }
        states.onReturn = { [weak runWatch] in runWatch?.startAfresh() }
        states.onChange = { [weak self] in self?.reportStates() }
        devices.onChange = { [weak self] in
            self?.reportDevices()
            self?.noticeNewPlayer()
        }
        follower?.onReport = { [weak self] in self?.pass(on: $0) }
        if let price = options.coinPrice { printCoinPrice(price) }
    }

    func start() {
        commands = makeCommands { [weak self] in self?.perform($0) }
        host.report(.started(PlayerDescription(
            title: options.title, usesGuns: usesGuns, keyboard: options.keyboard,
            stateSupport: options.stateSupport, isLinked: options.linked != nil,
            filters: PictureFilter.allCases.filter { $0.drawn(withGuns: usesGuns) == $0 }, filter: filter, volume: volume,
            speed: options.speedControl == nil ? nil : settings.speed,
            screens: screens,
            performance: options.performance.map {
                PerformanceChoice(preset: $0.offered(settings.performance), presets: $0.presets, effect: $0.effect)
            },
            forceFeedback: session.hasWheelForces ? settings.forceFeedback : nil,
            forwardsFilms: runWatch.noticed.contains(.film) ? settings.forwardsFilms : nil,
            sharesTimer: options.discSet == nil ? nil : settings.sharesTimer,
            discs: discs?.discs ?? [], disc: discs?.current, runHolds: [.emulatorPause] + runWatch.noticed, chosenRunHolds: settings.runHolds
        )))
        host.report(.layer((windowScreen ?? screen).sharedLayer))
        reportStates()
        reportDevices()
        audio.start()
        audio.volume = settings.volume
        clock.start(framesPerSecond: { [session] in session.framesPerSecond }) { [weak self] in
            self?.refresh(frames: $0, speed: $1)
        }
    }

    /// OmniEmu knows one player only, which speaks for both.
    private func pass(on report: PlayerReport) {
        switch report {
        case .layer: host.report(report)
        case .coins(let coins):
            followerCoins = coins
            reportCoins()
        case .started, .states, .canUseStates, .devices, .timer, .runHold, .disc, .vibration, .failed: break
        }
    }

    private func reportCoins() { host.report(.coins(coinMeter.coins + followerCoins)) }

    private func printCoinPrice(_ price: String) {
        guard let panel = screen.coinPanel, let print = coinPrinter.lens(price: price, size: panel.lens) else { return }
        screen.show(coinPrint: print)
    }

    /// Ends the game and writes its save.
    func stop() throws {
        devices.stopForces()
        clock.stop()
        audio.stop()
        defer { follower?.stop() }
        runClock.finish()
        try session.close()
    }

    private func refresh(frames: Int, speed: Double) {
        // Also while paused, for the menu that hands them out.
        devices.refresh()
        defer { reportChanges() }
        if isPaused || isHeld || isHeldByWindow {
            if !settings.runHolds.contains(.emulatorPause) { countTime(frames: frames) }
            // Still drawn, to show another filter or window size at once.
            showPicture()
            return
        }
        guard frames > 0 else { return }
        // First, so that both run at the same time.
        follower?.send(.run(frames: frames, speed: speed))
        for _ in 0 ..< frames {
            var samples = runFrame()
            if runWatch.isFilmPlaying { samples = [Int16](repeating: 0, count: samples.count) }
            audio.play(samples, inputRate: session.sampleRate * speed)
        }
        // Without its sound, which would only pile up.
        fastForward.run(while: { runWatch.isFilmPlaying }, frame: { _ = runFrame() })
        showPicture()
        saveBatteryIfDue(now: uptime.now)
        if session.wantsToQuit { onQuit?() }
    }

    /// Returns its sound.
    private func runFrame() -> [Int16] {
        updateInput()
        let samples = session.runFrame()
        passOnForces()
        watchRun()
        discs?.frameRan()
        states.resumeIfNeeded()
        return samples
    }

    /// They end by themselves when this is no longer called, as on a pause.
    private func passOnForces() {
        devices.feel(forceMixer.forces(wheel: session.wheelForces, shakes: session.takeShakes()), at: seat)
    }

    /// Counts the frame that just ran, unless the timer waits for something.
    private func watchRun() {
        guard runClock.timer.isRunning || runWatch.looksForFilms else { return }
        let framesTooMany = runWatch.frameRan()
        countTime(frames: 1)
        runClock.takeBack(Double(framesTooMany) / session.framesPerSecond)
    }

    private func countTime(frames: Int) {
        if runWatch.current == nil { runClock.advance(by: Double(frames) / session.framesPerSecond) }
    }

    private func showPicture() {
        showPicture(on: screen)
        if let windowScreen, isApart { showPicture(on: windowScreen) }
    }

    private func showPicture(on screen: GameScreen) {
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
        case .loadState: states.loadQuickState()
        case .reset: session.reset()
        case .suspend:
            guard states.suspend() else { return }
            follower?.send(.command(.suspend))
            onQuit?()
        }
    }

    // MARK: - What the other player of a linked game did

    /// `run` is for the clock, `tvInput` for what reads it.
    func follow(_ message: SeatMessage) {
        switch message {
        case .run, .tvInput: break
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

    /// The same for a game on the TV, whose window shows a part of it, the
    /// same as the TV, or nothing.
    func receiveFromWindow(_ message: HostMessage) {
        switch message {
        case .view(let viewport): windowScreen?.resize(to: viewport)
        case .input(let input):
            takeFromWindow(input)
        case .duplicate(let isWanted):
            wantsDuplicate = isWanted
            arrangeWindow()
        case .held(let isHeld):
            isHeldByWindow = isHeld
            if isHeld { tellWhetherStatesWork() }
        default: receive(message)
        }
    }

    private func takeFromWindow(_ input: HeldInput) {
        guard let windowScreen else { return receive(.input(input)) }
        // What touches one screen is not kept for the other.
        windowScreen.take(isApart ? input : HeldInput())
        var input = windowScreen.duplicates ? windowScreen.inDuplicate(input) : input
        if isApart { input.finger = nil }
        receive(.input(input))
    }

    private func tellWhetherStatesWork() {
        if options.stateSupport == .whilePlaying { host.report(.canUseStates(states.canSaveNow)) }
    }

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
            if isHeld { tellWhetherStatesWork() }
        case .filter(let filter): self.filter = filter
        case .volume(let volume): self.volume = volume
        case .speed(let speed): change(to: speed)
        case .screens(let screens): change(to: screens)
        case .performance(let preset):
            change(to: preset)
            follower?.send(.host(message))
        case .forceFeedback(let strength):
            settings.forceFeedback = strength
            forceMixer.forceFeedback = strength
            if strength == .off { devices.stopForces() }
            follower?.send(.host(message))
        case .vibration(let strength):
            settings.vibration = strength
            forceMixer.vibration = strength
            if strength == .off { devices.stopForces() }
            follower?.send(.host(message))
        case .takesPads(let takesPads):
            padGate.isOpen = takesPads
            follower?.send(.host(message))
        case .gunButtons(let texts):
            guns?.use(GunButtonLayout.layouts(from: texts))
            follower?.send(.host(message))
        case .keepState: keepState()
        case .loadState(let name): load(name)
        case .deleteState(let name): delete(name)
        case .loadQuickState:
            perform(.loadState)
            isPaused = false
        case .reset:
            perform(.reset)
            isPaused = false
        case .runTimer(let isRunning):
            runClock.run(isRunning)
            runWatch.startAfresh()
        case .resetTimer:
            runClock.reset()
            runWatch.startAfresh()
        case .runHolds(let holds):
            settings.runHolds = holds
            runWatch.chosen = holds
        case .shareTimer(let isShared):
            settings.sharesTimer = isShared
            runClock.move(to: isShared ? .allDiscs : .disc(discs?.current ?? options.firstDisc), takesTime: true)
            runWatch.startAfresh()
        case .forwardFilms(let isOn):
            settings.forwardsFilms = isOn
            runWatch.looksForFilms = isOn
        case .insertDisc(let disc): discs?.insert(disc)
        case .coinPrice(let price):
            printCoinPrice(price)
            follower?.send(.host(message))
        // Only for the window beside a TV.
        case .duplicate: break
        case .quit: onQuit?()
        }
    }

    private func discChanged(to disc: Int) {
        host.report(.disc(disc))
        screen.flash(String(localized: "Disc \(disc)"))
        if options.discSet == nil || !settings.sharesTimer { runClock.move(to: .disc(disc), takesTime: false) }
    }

    /// Says once how to get to the controls, where nothing else would: a
    /// computer's game has the mouse and all the keys that bring them up.
    private func showHint() {
        guard let hint else { return }
        self.hint = nil
        screen.flash(hint, for: .seconds(6))
    }

    /// Tells what may also change without having been asked for, as when a
    /// state is loaded.
    private func reportChanges() {
        if runClock.timer != reportedTimer {
            reportedTimer = runClock.timer
            host.report(.timer(runClock.timer))
        }
        let hold = runClock.timer.isRunning ? runWatch.current : nil
        if hold != reportedHold {
            reportedHold = hold
            host.report(.runHold(hold))
        }
        if session.hasShakes, !hasReportedShakes {
            hasReportedShakes = true
            host.report(.vibration(settings.vibration))
        }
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
            arrangeWindow()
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

    private func change(to screens: ConsoleScreens) {
        guard let control = options.screenControl, self.screens?.offered.contains(screens) == true else { return }
        settings.screens = screens
        self.screens?.screens = screens
        arrange()
        session.change(coreOptions: control.coreOptions(for: screens))
    }

    private func arrange() {
        if let control = options.screenControl, let screens = screens?.screens {
            screen.arrangement = control.arrangement(for: screens)
        }
        arrangeWindow()
    }

    /// The TV's picture has been through the filter already.
    private func arrangeWindow() {
        let part = screens.flatMap { options.screenControl?.windowArrangement(for: $0.screens) }
        windowScreen?.arrangement = part ?? .whole
        windowScreen?.filter = part == nil ? .pixels : filter
        windowScreen?.duplicates = part == nil && wantsDuplicate
    }

    /// OmniEmu's window shows a part of the game, too.
    private var isApart: Bool { screens?.screens == .apart }

    private func change(to preset: PerformancePreset) {
        guard let tuning = options.performance else { return }
        settings.performance = preset
        switch tuning.effect {
        case .atOnce: session.change(coreOptions: tuning.coreOptions(for: preset))
        // Told here as well as in the menu, which a shortcut does not show.
        case .atNextStart:
            guard preset != startPreset else { return }
            screen.flash(String(localized: "The performance setting changes the next time you start the game"))
        }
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
        let slots = screen.coinTargets(aspectRatio: session.aspectRatio)
        if let guns {
            let aimed = seat.own(of: guns.states()).map(seat.aimed)
            var current = aimed.isEmpty ? [screen.mouseGun] : aimed
            if let target = slots.first {
                if current[0].trigger, !wasTriggerHeld {
                    NSLog("OmniEmuPlayer: shot at %.3f %.3f, coin button at %.3f %.3f, reach %.3f %.3f",
                          current[0].x, current[0].y, target.center.x, target.center.y, target.extent.x, target.extent.y)
                }
                wasTriggerHeld = current[0].trigger
            }
            coins.take(&current, at: slots)
            let picture = screen.picturePlacement(aspectRatio: session.aspectRatio)
            var input = ControllerInput(
                guns: current.map { $0.aimed(at: picture) }, pads: pads, analogs: analogs
            )
            gunAdapter.adapt(&input)
            session.guns = input.guns
            pads = input.pads
            analogs = input.analogs
        } else {
            // A click on a slot is a coin in every game.
            var pointer = [screen.mouseGun]
            coins.take(&pointer, at: slots)
        }
        if options.screenControl != nil {
            let touched = isApart ? windowScreen ?? screen : screen
            screen.mouseTouches = false
            touched.mouseTouches = !devices.steersWithMouse
            session.touch = touched.nextTouch(aspectRatio: session.aspectRatio)
        }
        let glow = coins.press(after: 1 / session.framesPerSecond)
        for (player, light) in glow.enumerated() where light == .coinFalling {
            // Someone without a pad has a coin switch too.
            while pads.count <= player { pads.append(JoypadState()) }
            pads[player][.select] = true
        }
        screen.coinSlotGlow = glow
        // Also those from a gun's or a pad's own coin button.
        if options.arcadeSet != nil, coinMeter.count(pads.map { $0[.select] }) { reportCoins() }
        session.joypads = pads
        session.analogs = analogs
        screen.controls.follow(
            CabinetControls(pad: pads.first ?? JoypadState(), analog: analogs.first ?? AnalogState()), for: 1 / session.framesPerSecond
        )
    }

    private func saveBatteryIfDue(now: TimeInterval) {
        guard now - lastBatterySave >= Self.batterySaveInterval else { return }
        lastBatterySave = now
        runClock.save()
        do {
            try session.saveBattery()
        } catch {
            NSLog("OmniEmuPlayer: cannot write the save: %@", error.localizedDescription)
        }
    }
}
