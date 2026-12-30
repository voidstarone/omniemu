/// Lets several listeners have the Home button. A pad's button reports to one
/// handler only, and whoever stopped first would take it from the others.
@MainActor
final class SharedHomeButton {
    @MainActor
    private final class Listener: HomeButtonMonitor {
        var onPressed: (() -> Void)?
        let isWanted: () -> Bool
        private let button: SharedHomeButton

        init(button: SharedHomeButton, isWanted: @escaping () -> Bool) {
            self.button = button
            self.isWanted = isWanted
        }

        func start() { button.add(self) }
        func stop() { button.remove(self) }
    }

    private let monitor: HomeButtonMonitor
    private var listeners: [Listener] = []

    init(monitor: HomeButtonMonitor) {
        self.monitor = monitor
        monitor.onPressed = { [weak self] in
            for listener in self?.listeners ?? [] where listener.isWanted() { listener.onPressed?() }
        }
    }

    /// - Parameter isWanted: whether presses are meant for this listener.
    func monitor(when isWanted: @escaping () -> Bool) -> HomeButtonMonitor {
        Listener(button: self, isWanted: isWanted)
    }

    private func add(_ listener: Listener) {
        guard !listeners.contains(where: { $0 === listener }) else { return }
        listeners.append(listener)
        if listeners.count == 1 { monitor.start() }
    }

    private func remove(_ listener: Listener) {
        guard listeners.contains(where: { $0 === listener }) else { return }
        listeners.removeAll { $0 === listener }
        if listeners.isEmpty { monitor.stop() }
    }
}
