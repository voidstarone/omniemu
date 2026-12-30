import Foundation
import PlayerControl

/// Which of a game's timers is meant.
public enum RunTimerPlace: Hashable, Sendable {
    case allDiscs
    /// The only one, for a game on one disc.
    case disc(Int)
}

/// The running game's speedrun timer. It goes on where it stood when the game
/// was last left. The discs of one game can share a timer
/// or have one each.
@MainActor
public final class RunClock {
    /// Where a timer is kept, and what is known of it there.
    private struct Kept {
        let store: RunTimerStoring
        /// Nil until there is one.
        var timer: RunTimer?
        /// What is in the file, or on its way there.
        var saved: RunTimer

        init(_ store: RunTimerStoring) {
            self.store = store
            timer = store.load()
            saved = timer ?? RunTimer()
        }
    }

    public private(set) var timer: RunTimer
    private var kept: [RunTimerPlace: Kept]
    private var place: RunTimerPlace
    private let onFailure: @Sendable (Error) -> Void
    /// Writes in order, away from the game. A queue, because the last write has
    /// to be waited for as the process ends.
    private let writing = DispatchQueue(label: "com.tlee.OmniEmu.Player.timer", qos: .utility)

    /// - Parameter stores: read now, so that a change of discs needs no disk.
    public init(
        stores: [RunTimerPlace: RunTimerStoring], place: RunTimerPlace, onFailure: @escaping @Sendable (Error) -> Void
    ) {
        kept = stores.mapValues(Kept.init)
        self.place = place
        timer = kept[place]?.saved ?? RunTimer()
        self.onFailure = onFailure
    }

    /// The game ran for this long.
    public func advance(by seconds: Double) { timer.advance(by: seconds) }

    /// Time that turns out not to count.
    public func takeBack(_ seconds: Double) { timer.takeBack(seconds) }

    public func run(_ isRunning: Bool) { timer.run(isRunning) }

    /// Back to zero, and stopped. Its starts still count.
    public func reset() { timer.reset() }

    /// Goes back to where a save state has it. The starts since then still
    /// count.
    public func restore(_ timer: RunTimer) {
        self.timer = RunTimer(seconds: timer.seconds, isRunning: timer.isRunning, starts: max(timer.starts, self.timer.starts))
    }

    /// Goes over to another timer, running or not as the present one, which
    /// keeps its time.
    /// - Parameter takesTime: one that was never used goes on from the present
    ///   time, not from zero.
    public func move(to next: RunTimerPlace, takesTime: Bool) {
        guard next != place, kept[next] != nil else { return }
        save()
        kept[place]?.timer = timer
        place = next
        let from = kept[next]?.timer ?? (takesTime ? timer : RunTimer())
        timer = RunTimer(seconds: from.seconds, isRunning: timer.isRunning, starts: from.starts)
    }

    /// Writes the timer out if it changed, so that a crash costs little.
    public func save() {
        guard let now = kept[place], timer != now.saved else { return }
        kept[place]?.saved = timer
        writing.async { [store = now.store, timer, onFailure] in
            do { try store.save(timer) } catch { onFailure(error) }
        }
    }

    /// Saves, and returns once everything is written.
    public func finish() {
        save()
        writing.sync {}
    }
}
