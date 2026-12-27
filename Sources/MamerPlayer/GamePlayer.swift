import AppKit
import LibretroPlayerLib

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
    private var pacer: FramePacer
    private var displayLink: CADisplayLink?
    private var lastBatterySave: TimeInterval = 0

    init(session: LibretroSession) throws {
        self.session = session
        view = GameView(renderer: try MetalRenderer())
        audio = AudioOutput()
        pacer = FramePacer(framesPerSecond: session.framesPerSecond)
        super.init()
        view.onQuit = { [weak self] in self?.onQuit?() }
    }

    func start() {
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
            session.joypads = currentJoypads()
            let samples = session.runFrame()
            audio.pipeline.write(samples, inputRate: session.sampleRate * pacer.speed)
        }
        view.show(session.frame, aspectRatio: session.aspectRatio)
        saveBatteryIfDue(now: link.timestamp)
        if session.wantsToQuit { onQuit?() }
    }

    /// The keyboard plays alongside the first pad.
    private func currentJoypads() -> [JoypadState] {
        var pads = gamepads.states()
        if pads.isEmpty { pads.append(JoypadState()) }
        pads[0] = pads[0].union(view.keyboard)
        return pads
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
