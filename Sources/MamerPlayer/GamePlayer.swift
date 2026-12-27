import AppKit
import LibretroPlayerLib
import PlayerControl

/// Runs the session in step with the display and connects it to the
/// screen, the speakers and the pads.
@MainActor
final class GamePlayer: NSObject {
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

    init(session: LibretroSession, options: PlayerOptions) throws {
        self.session = session
        self.options = options
        guns = options.usesGuns ? GunInput() : nil
        view = GameView(renderer: try MetalRenderer())
        audio = AudioOutput()
        pacer = FramePacer(framesPerSecond: session.framesPerSecond)
        super.init()
        view.showsPointer = options.usesGuns
        view.onQuit = { [weak self] in self?.onQuit?() }
    }

    func start() {
        if options.resumes { resume() }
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
            audio.pipeline.write(samples, inputRate: session.sampleRate * pacer.speed)
        }
        view.show(session.frame, aspectRatio: session.aspectRatio)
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
        attempt("continue where you left off") {
            try session.load(state: Data(contentsOf: options.stateFiles.suspended))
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
        var pads = gamepads.states()
        if pads.isEmpty { pads.append(JoypadState()) }
        pads[0] = pads[0].union(view.keyboard)
        if let guns {
            let connected = guns.states()
            let current = connected.isEmpty ? [view.mouseGun] : connected
            let size = view.bounds.size
            let extent = PictureFit.extent(aspectRatio: session.aspectRatio, width: size.width, height: size.height)
            session.guns = current.map { $0.aimed(atPictureCovering: extent) }
            if options.gunsAreZappers { closeZapperSwitches() }
            for gun in current {
                pads[0] = pads[0].union(gun.pad)
                if options.gunsAreZappers, gun.start { pads[0][.start] = true }
            }
        }
        session.joypads = pads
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
