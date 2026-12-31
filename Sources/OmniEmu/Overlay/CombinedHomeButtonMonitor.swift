import Clocks
import Foundation

/// Listens to several Home button sources at once. A pad seen by more than
/// one of them reports each press twice, which would open and instantly
/// close the overlay, so presses close together count as one.
@MainActor
final class CombinedHomeButtonMonitorImpl: HomeButtonMonitor {
    static let duplicateWindow: TimeInterval = 0.25

    var onPressed: (() -> Void)?
    private let monitors: [HomeButtonMonitor]
    private let clock: UptimeClock
    private var lastPress: TimeInterval?

    init(
        monitors: [HomeButtonMonitor],
        clock: UptimeClock
    ) {
        self.monitors = monitors
        self.clock = clock
        for monitor in monitors {
            monitor.onPressed = { [weak self] in self?.pressed() }
        }
    }

    func start() {
        for monitor in monitors { monitor.start() }
    }

    func stop() {
        for monitor in monitors { monitor.stop() }
        lastPress = nil
    }

    private func pressed() {
        let now = clock.now
        if let lastPress, now - lastPress < Self.duplicateWindow { return }
        lastPress = now
        onPressed?()
    }
}
