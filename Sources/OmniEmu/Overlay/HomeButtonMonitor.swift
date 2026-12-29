import Foundation
import GameController

/// Reports presses of a controller's PS / Xbox button.
@MainActor
protocol HomeButtonMonitor: AnyObject {
    var onPressed: (() -> Void)? { get set }
    func start()
    func stop()
}

/// Watches every pad the Game Controller framework manages. The game, not
/// OmniEmu, is frontmost while this runs, so it switches on background
/// controller events for its lifetime; the overlay's own pad navigation
/// depends on that too.
///
/// macOS keeps the Home button itself from background clients whatever the
/// element's gesture preference (seen with a DualSense on macOS 27.2), so
/// this source only catches presses while OmniEmu is frontmost;
/// `HIDHomeButtonMonitorImpl` covers the game.
@MainActor
final class GameControllerHomeButtonMonitorImpl: HomeButtonMonitor {
    var onPressed: (() -> Void)?
    private var observer: NSObjectProtocol?
    private let notifications: NotificationCenter

    init(notifications: NotificationCenter) {
        self.notifications = notifications
    }

    func start() {
        guard observer == nil else { return }
        GCController.shouldMonitorBackgroundEvents = true
        observer = notifications.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.watchConnectedControllers() }
        }
        watchConnectedControllers()
    }

    func stop() {
        guard let observer else { return }
        notifications.removeObserver(observer)
        self.observer = nil
        for button in homeButtons() {
            button.pressedChangedHandler = nil
            button.preferredSystemGestureState = .enabled
        }
        GCController.shouldMonitorBackgroundEvents = false
    }

    private func watchConnectedControllers() {
        // A connect notification can still be in flight after stop().
        guard observer != nil else { return }
        for button in homeButtons() {
            button.preferredSystemGestureState = .disabled
            button.pressedChangedHandler = { [weak self] _, _, isPressed in
                guard isPressed else { return }
                Task { @MainActor in self?.onPressed?() }
            }
        }
    }

    private func homeButtons() -> [GCControllerButtonInput] {
        GCController.controllers().compactMap { $0.extendedGamepad?.buttonHome }
    }
}
