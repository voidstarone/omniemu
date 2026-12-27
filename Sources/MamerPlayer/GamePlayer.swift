import AppKit
import LibretroPlayerLib
import PlayerControl

/// Runs the session in step with the display and connects it to the
/// screen, the speakers and the pads.
@MainActor
final class GamePlayer: NSObject {
    /// Some cores take a state only once they have started, which takes
    /// PPSSPP a few seconds.
    private static let resumeAttempts = 600
    /// Saves are also written while playing, so a crash costs little.
    private static let batterySaveInterval: TimeInterval = 5

    let view: GameView
    /// The player or the core asked to end the game.
    var onQuit: (() -> Void)?

    private let session: LibretroSession
    private let audio: AudioOutput
    private let gamepads = GamepadInput()
    /// Nil for games played without guns.
    private let guns: GunInput?
    private let options: PlayerOptions
    private var zapperTriggers: [ZapperTrigger] = []
    private var commands: PlayerCommandReceiver?
    private var pacer: FramePacer
    private var displayLink: CADisplayLink?
    private var lastBatterySave: TimeInterval = 0
    /// Frames left in which to load the suspended state.
    private var resumeAttempts: Int

    init(session: LibretroSession, options: PlayerOptions) throws {
        self.session = session
        self.options = options
        resumeAttempts = options.resumes ? Self.resumeAttempts : 0
        guns = options.usesGuns ? GunInput() : nil
        view = GameView(renderer: try MetalRenderer())
        audio = AudioOutput()
        pacer = FramePacer(framesPerSecond: session.framesPerSecond)
        super.init()
        view.showsPointer = options.usesGuns
        view.onQuit = { [weak self] in self?.onQuit?() }
    }

    func start() {
        commands = PlayerCommandReceiver { [weak self] in self?.perform($0) }
        audio.start()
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
        guard frames > 0 else { return }
        for _ in 0 ..< frames {
            updateInput()
            let samples = session.runFrame()
            if resumeAttempts > 0 { resume() }
            audio.pipeline.write(samples, inputRate: session.sampleRate * pacer.speed)
        }
        if let picture = session.hardwareFrame {
            view.show(picture, aspectRatio: session.aspectRatio)
        } else {
            view.show(session.frame, aspectRatio: session.aspectRatio)
        }
        saveBatteryIfDue(now: link.timestamp)
        if session.wantsToQuit { onQuit?() }
    }

    // MARK: - Commands from Mamer

    private func perform(_ command: PlayerCommand) {
        let files = options.stateFiles
        switch command {
        case .saveState:
            attempt("save the state", success: "State saved") { try writeState(to: files.quick) }
        case .loadState:
            attempt("load the state", success: "State loaded") { try session.load(state: Data(contentsOf: files.quick)) }
        case .reset:
            session.reset()
        case .suspend:
            if attempt("save your place", { try writeState(to: files.suspended) }) { onQuit?() }
        }
    }

    /// Continues a suspended game. One that cannot be continued starts from
    /// the beginning.
    private func resume() {
        resumeAttempts -= 1
        do {
            try session.load(state: Data(contentsOf: options.stateFiles.suspended))
            resumeAttempts = 0
        } catch LibretroError.stateRejected where resumeAttempts > 0 {
            // Not ready yet; the next frame tries again.
        } catch {
            resumeAttempts = 0
            attempt("continue where you left off") { throw error }
        }
    }

    private func writeState(to file: URL) throws {
        let state = try session.state()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try state.write(to: file, options: .atomic)
    }

    @discardableResult
    private func attempt(_ action: String, success: String? = nil, _ work: () throws -> Void) -> Bool {
        do {
            try work()
            if let success { view.flash(success) }
            return true
        } catch {
            NSLog("MamerPlayer: cannot %@: %@", action, error.localizedDescription)
            view.flash("Could not \(action)")
            return false
        }
    }

    // MARK: - Input

    /// The keyboard plays alongside the first pad, as do the guns' own
    /// d-pads, which the consoles' guns did not have.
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
            session.guns = current.map { $0.aimed(atPictureCovering: extent) }
            if options.gunStartIsB {
                for index in session.guns.indices where session.guns[index].start { session.guns[index].auxiliaryB = true }
            }
            if options.gunsAreZappers { closeZapperSwitches() }
            for gun in current {
                pads[0] = pads[0].union(gun.pad)
                if options.gunsAreZappers, gun.start { pads[0][.start] = true }
            }
        }
        session.joypads = pads
        session.analogs = analogs
    }

    private func closeZapperSwitches() {
        while zapperTriggers.count < session.guns.count { zapperTriggers.append(ZapperTrigger()) }
        for index in session.guns.indices {
            session.guns[index] = zapperTriggers[index].apply(to: session.guns[index])
        }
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
