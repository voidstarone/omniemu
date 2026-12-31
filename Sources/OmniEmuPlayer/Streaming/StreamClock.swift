import Clocks
import Dispatch
import LibretroPlayerLib
import QuartzCore

/// Runs at the TV's rate, whatever the Mac's own displays do.
@MainActor
final class StreamClockImpl: FrameClock {
    private let interval: Double
    private var pacer = FramePacer(framesPerSecond: 60)
    private var timer: DispatchSourceTimer?

    private let clock: UptimeClock

    init(refreshesPerSecond: Int, clock: UptimeClock) {
        interval = 1 / Double(refreshesPerSecond)
        self.clock = clock
    }

    func start(framesPerSecond: @escaping () -> Double, onTick: @escaping (_ frames: Int, _ speed: Double) -> Void) {
        stop()
        // Strict, or macOS puts wake-ups together to save power.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pacer.framesPerSecond = framesPerSecond()
                let frames = self.pacer.framesToRun(at: self.clock.now, refreshInterval: self.interval)
                onTick(frames, self.pacer.speed)
            }
        }
        timer.activate()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func move(to display: UInt32?) {}
}
