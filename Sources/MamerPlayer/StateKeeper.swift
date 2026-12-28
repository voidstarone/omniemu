import Foundation
import LibretroPlayerLib

/// Saves the running game and goes back to what was saved: the quick state,
/// the library of states and the one a game is suspended with.
@MainActor
final class StateKeeper {
    /// Some cores take a state only once they have started, which takes
    /// PPSSPP a few seconds.
    private static let resumeAttempts = 600

    /// Reports how it went, for the screen.
    var onMessage: ((String) -> Void)?

    private let session: LibretroSession
    private let store: SaveStateStore
    private let now: () -> Date
    /// Frames left in which to load the suspended state.
    private var resumeAttempts: Int
    /// Read once, however many attempts it takes.
    private var suspended: Data?

    init(session: LibretroSession, store: SaveStateStore, resumes: Bool, now: @escaping () -> Date = Date.init) {
        self.now = now
        self.session = session
        self.store = store
        resumeAttempts = resumes ? Self.resumeAttempts : 0
    }

    var saved: [SavedState] { store.all() }
    var hasQuickState: Bool { store.hasQuickState }

    func saveQuickState() {
        attempt(.save) { try store.write(session.state(), to: store.files.quick) }
    }

    func loadQuickState() { load(store.files.quick) }

    /// Keeps the current state beside the earlier ones.
    func keepState() {
        attempt(.save) {
            try store.add(session.state(), picture: session.thumbnail(), date: now())
        }
    }

    func load(_ state: SavedState) { load(state.file) }

    func delete(_ state: SavedState) {
        attempt(.delete) { try store.delete(state) }
    }

    /// False when the state could not be written.
    func suspend() -> Bool {
        attempt(.suspend) { try store.write(session.state(), to: store.files.suspended) }
    }

    /// Continues a suspended game; call after every frame. One that cannot
    /// be continued starts from the beginning.
    func resumeIfNeeded() {
        guard resumeAttempts > 0 else { return }
        resumeAttempts -= 1
        do {
            let state = try suspended ?? store.read(store.files.suspended)
            suspended = state
            try session.load(state: state)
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
        attempt(.load) { try session.load(state: store.read(file)) }
    }

    /// Something done with a state, and what the screen says about it.
    private enum Action: String {
        case save, load, delete, suspend, resume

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
            return true
        } catch {
            NSLog("MamerPlayer: cannot %@ a state: %@", action.rawValue, error.localizedDescription)
            onMessage?(action.failure)
            return false
        }
    }
}
