import Clocks
import Foundation
import LibretroPlayerLib
import PlayerControl

/// Saves the running game and goes back to what was saved: the quick state,
/// the library of states and the one a game is suspended with.
@MainActor
final class StateKeeper {
    /// Some cores take a state only once they have started, which takes
    /// PPSSPP a few seconds.
    private static let resumeAttempts = 600

    /// Reports how it went, for the screen.
    var onMessage: ((String) -> Void)?
    /// Called when a state was written or deleted.
    var onChange: (() -> Void)?

    /// Called when the game went back to a state.
    var onReturn: (() -> Void)?

    private let session: LibretroSession
    private let store: SaveStateStore
    /// Saved with every state, and set back with it.
    private let clock: RunClock
    /// Nil for a game on one disc.
    private let discs: DiscChanger?
    private let dates: DateClock
    /// Frames left in which to load the suspended state.
    private var resumeAttempts: Int
    /// Read once, however many attempts it takes.
    private var suspended: KeptState?

    init(
        session: LibretroSession, store: SaveStateStore, clock: RunClock, discs: DiscChanger? = nil, resumes: Bool, dates: DateClock
    ) {
        self.clock = clock
        self.discs = discs
        self.dates = dates
        self.session = session
        self.store = store
        resumeAttempts = resumes ? Self.resumeAttempts : 0
    }

    var saved: [SavedState] { store.all() }
    var hasQuickState: Bool { store.hasQuickState }
    /// Makes a state to find out, because cores announce a size for one even
    /// when they then refuse.
    var canSaveNow: Bool { (try? session.state()) != nil }

    func loadQuickState() { load(store.files.quick) }

    /// Keeps the current state beside the earlier ones.
    @discardableResult
    func keepState() -> Date {
        let date = dates.now
        keepState(from: date)
        return date
    }

    func keepState(from date: Date) {
        attempt(.save) {
            try store.add(current(), picture: session.thumbnail(), date: date)
        }
    }

    func load(_ state: SavedState) { load(state.file) }

    /// States kept before there were two boards have no counterpart.
    func loadState(named name: String) { store.state(named: name).map(load) }
    func deleteState(named name: String) { store.state(named: name).map(delete) }

    func delete(_ state: SavedState) {
        attempt(.delete) { try store.delete(state) }
    }

    /// False when the state could not be written.
    func suspend() -> Bool {
        attempt(.suspend) { try store.write(current(), to: store.files.suspended) }
    }

    /// Continues a suspended game; call after every frame. One that cannot
    /// be continued starts from the beginning.
    func resumeIfNeeded() {
        guard resumeAttempts > 0 else { return }
        resumeAttempts -= 1
        do {
            let state = try suspended ?? store.read(store.files.suspended)
            suspended = state
            try goBack(to: state)
            resumeAttempts = 0
        } catch LibretroError.stateRejected where resumeAttempts > 0 {
            // Not ready yet; the next frame tries again.
            return
        } catch {
            resumeAttempts = 0
            attempt(.resume) { throw error }
        }
        suspended = nil
    }

    private func load(_ file: URL) {
        attempt(.load) { try goBack(to: store.read(file)) }
    }

    private func current() throws -> KeptState {
        discs?.settle()
        return KeptState(machine: try session.state(), timer: clock.timer, disc: discs?.current)
    }

    /// The timer stays as it is when the core refuses the state, or when the
    /// state is from before there was a timer.
    private func goBack(to state: KeptState) throws {
        // The machine goes on reading the disc it had. One from before discs
        // were noted must at least find the drive closed.
        discs?.settle()
        if let disc = state.disc { try discs?.have(disc) }
        try session.load(state: state.machine)
        if let timer = state.timer { clock.restore(timer) }
        onReturn?()
    }

    /// Something done with a state, and what the screen says about it.
    private enum Action: String {
        case save, load, delete, suspend, resume

        var changesStates: Bool { self == .save || self == .delete }

        /// Nil where the game ending or going on says enough.
        var success: String? {
            switch self {
            case .save: String(localized: "State saved")
            case .load: String(localized: "State loaded")
            case .delete: String(localized: "State deleted")
            case .suspend, .resume: nil
            }
        }

        var failure: String {
            switch self {
            case .save: String(localized: "Could not save the state")
            case .load: String(localized: "Could not load the state")
            case .delete: String(localized: "Could not delete the state")
            case .suspend: String(localized: "Could not save your place")
            case .resume: String(localized: "Could not continue where you left off")
            }
        }
    }

    @discardableResult
    private func attempt(_ action: Action, _ work: () throws -> Void) -> Bool {
        do {
            try work()
            if let success = action.success { onMessage?(success) }
            if action.changesStates { onChange?() }
            return true
        } catch {
            NSLog("OmniEmuPlayer: cannot %@ a state: %@", action.rawValue, error.localizedDescription)
            onMessage?(action.failure)
            return false
        }
    }
}
