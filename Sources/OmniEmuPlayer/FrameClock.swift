import AppKit
import LibretroPlayerLib

/// Says when the game runs on.
@MainActor
protocol FrameClock: AnyObject {
    /// `onTick` gets the frames to run now, which may be none, and how much
    /// faster than usual that makes the game.
    func start(framesPerSecond: @escaping () -> Double, onTick: @escaping (_ frames: Int, _ speed: Double) -> Void)
    func stop()
    /// The game is shown on this display now.
    func move(to display: UInt32?)
}

/// Runs in step with the display that shows the game.
@MainActor
final class DisplayClockImpl: NSObject, FrameClock {
    private var pacer = FramePacer(framesPerSecond: 60)
    private var link: CADisplayLink?
    private var framesPerSecond: () -> Double = { 60 }
    private var onTick: ((Int, Double) -> Void)?
    private var display: UInt32?
    private let screens: () -> [NSScreen]

    init(screens: @escaping () -> [NSScreen]) {
        self.screens = screens
    }

    func start(framesPerSecond: @escaping () -> Double, onTick: @escaping (Int, Double) -> Void) {
        self.framesPerSecond = framesPerSecond
        self.onTick = onTick
        follow(display)
    }

    func move(to display: UInt32?) {
        guard display != self.display || link == nil else { return }
        self.display = display
        if onTick != nil { follow(display) }
    }

    private func follow(_ display: UInt32?) {
        link?.invalidate()
        let screens = screens()
        let screen = screens.first { $0.displayID != nil && $0.displayID == display } ?? screens.first
        link = screen?.displayLink(target: self, selector: #selector(refresh(_:)))
        link?.add(to: .main, forMode: .common)
    }

    func stop() {
        onTick = nil
        link?.invalidate()
        link = nil
    }

    @objc private func refresh(_ link: CADisplayLink) {
        pacer.framesPerSecond = framesPerSecond()
        let frames = pacer.framesToRun(at: link.timestamp, refreshInterval: link.duration)
        onTick?(frames, pacer.speed)
    }
}

/// Runs whenever the leading player does, see `SeatMessage.run`.
@MainActor
final class LeaderClockImpl: FrameClock {
    /// More have piled up only when this player could not keep up.
    private static let mostFrames = 4

    private var onTick: ((Int, Double) -> Void)?

    func start(framesPerSecond: @escaping () -> Double, onTick: @escaping (Int, Double) -> Void) {
        self.onTick = onTick
    }

    func stop() { onTick = nil }
    func move(to display: UInt32?) {}

    func run(frames: Int, speed: Double) { onTick?(min(frames, Self.mostFrames), speed) }
}

private extension NSScreen {
    var displayID: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
