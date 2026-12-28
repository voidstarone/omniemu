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
        attempt("save the state", success: "State saved") { try store.write(session.state(), to: store.files.quick) }
    }

    func loadQuickState() { load(store.files.quick) }

    /// Keeps the current state beside the earlier ones.
    func keepState() {
        attempt("save the state", success: "State saved") {
            try store.add(session.state(), picture: session.thumbnail(), date: now())
        }
    }

    func load(_ state: SavedState) { load(state.file) }

    func delete(_ state: SavedState) {
        attempt("delete the state", success: "State deleted") { try store.delete(state) }
    }

    /// False when the state could not be written.
    func suspend() -> Bool {
        attempt("save your place") { try store.write(session.state(), to: store.files.suspended) }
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
            attempt("continue where you left off") { throw error }
        }
        suspended = nil
    }

    private func load(_ file: URL) {
        attempt("load the state", success: "State loaded") { try session.load(state: store.read(file)) }
    }

    @discardableResult
    private func attempt(_ action: String, success: String? = nil, _ work: () throws -> Void) -> Bool {
        do {
            try work()
            if let success { onMessage?(success) }
            return true
        } catch {
            NSLog("MamerPlayer: cannot %@: %@", action, error.localizedDescription)
            onMessage?("Could not \(action)")
            return false
        }
    }
}
