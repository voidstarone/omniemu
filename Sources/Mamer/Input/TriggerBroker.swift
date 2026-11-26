import Foundation

/// Owns the observer registries and the armed-trigger consumption of the
/// multi-cursor pipeline, so the facade neither stores observers nor
/// hand-rolls trigger delivery.
@MainActor
final class TriggerBroker {
    private var changeObservers = ObserverRegistry<Void>()
    private var triggerObservers = ObserverRegistry<CursorState>()

    /// Registers for cursor movement/state changes. Multiple consumers can
    /// subscribe without overwriting each other.
    @discardableResult
    func addChangeObserver(_ handler: @escaping () -> Void) -> UUID {
        changeObservers.add(handler)
    }

    func removeChangeObserver(_ token: UUID) {
        changeObservers.remove(token)
    }

    /// Registers for gun button presses. Multiple consumers can subscribe
    /// without overwriting each other.
    @discardableResult
    func addTriggerObserver(_ handler: @escaping (CursorState) -> Void) -> UUID {
        triggerObservers.add(handler)
    }

    func removeTriggerObserver(_ token: UUID) {
        triggerObservers.remove(token)
    }

    func notifyChange() {
        changeObservers.notify(())
    }

    /// Disarms every armed trigger in the snapshot and returns the
    /// disarmed snapshot plus the delivered states. Disarm callbacks and
    /// the facade's own state commit must happen between; trigger
    /// observers are notified afterwards through `notifyTrigger`, never
    /// while any exclusive access to the facade's cursors array is held
    /// (a handler can rebuild that array — e.g. calibration finishing and
    /// opening cabinet mode — and overlapping access would trap).
    func consumeArmed(
        from cursors: [CursorState],
        disarmSystem: () -> Void,
        disarmDevice: (UInt64) -> Void
    ) -> (snapshot: [CursorState], triggers: [CursorState]) {
        var snapshot = cursors
        var triggers: [CursorState] = []
        for (i, var state) in snapshot.enumerated() where state.triggerArmed {
            state.triggerArmed = false
            snapshot[i] = state
            if state.id == 0 {
                disarmSystem()
            } else {
                disarmDevice(state.id)
            }
            triggers.append(state)
        }
        return (snapshot, triggers)
    }

    func notifyTrigger(_ state: CursorState) {
        triggerObservers.notify(state)
    }
}
