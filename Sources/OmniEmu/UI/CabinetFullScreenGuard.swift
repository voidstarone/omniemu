import AppKit

/// Keeps the cabinet window from ever showing outside its own full-screen
/// Space. The window stays transparent until the full-screen transition
/// starts; the request waits for the app to become active (AppKit ignores
/// `toggleFullScreen` for an inactive app, e.g. while OmniEmu is still
/// launching straight into cabinet mode); a failed or ignored request is
/// retried once, then `onGiveUp` ends cabinet mode instead of leaving a
/// screen-sized window over the desktop with the dock and menu bar.
@MainActor
final class CabinetFullScreenGuard {
    /// How long a request may go without the transition starting before
    /// it counts as ignored.
    static let transitionTimeout: TimeInterval = 3
    /// Failed or ignored requests tolerated per entry; the next one gives up.
    static let maxFailures = 2

    private weak var window: NSWindow?
    private let app: AppActivating
    private let notifications: NotificationCenter
    private var failures = 0
    private var watchdog: Timer?
    private var activationObserver: NSObjectProtocol?
    /// Called when full screen could not be reached; the owner leaves
    /// cabinet mode.
    var onGiveUp: (() -> Void)?

    init(window: NSWindow, app: AppActivating, notifications: NotificationCenter) {
        self.window = window
        self.app = app
        self.notifications = notifications
    }

    private var isFullScreen: Bool {
        window?.styleMask.contains(.fullScreen) == true
    }

    /// Starts an entry: hides the window until full screen begins and
    /// requests it. A window already in full screen just stays visible.
    func enter() {
        cancel()
        failures = 0
        guard !isFullScreen else { return }
        window?.alphaValue = 0
        request()
    }

    /// Re-requests full screen for a visible window that dropped out of
    /// it (e.g. after a game ran in another Space).
    func ensureFullScreen() {
        guard window?.isVisible == true, !isFullScreen, watchdog == nil, activationObserver == nil else { return }
        enter()
    }

    /// Stops waiting and makes the window opaque again. Called when the
    /// cabinet exits.
    func cancel() {
        watchdog?.invalidate()
        watchdog = nil
        if let activationObserver {
            notifications.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        window?.alphaValue = 1
    }

    // MARK: - Window delegate forwarding

    func windowWillEnterFullScreen() {
        watchdog?.invalidate()
        watchdog = nil
        window?.alphaValue = 1
    }

    func windowDidEnterFullScreen() {
        window?.alphaValue = 1
    }

    func windowDidFailToEnterFullScreen() {
        NSLog("OmniEmu cabinet: full-screen transition failed")
        retryOrGiveUp()
    }

    // MARK: - Requesting

    private func request() {
        guard !isFullScreen else {
            window?.alphaValue = 1
            return
        }
        guard app.isActive else {
            // Ask once the app is frontmost; the watchdog still bounds
            // the wait.
            waitForActivation()
            armWatchdog()
            return
        }
        NSLog("OmniEmu cabinet: requesting full screen (failures so far %d)", failures)
        window?.toggleFullScreen(nil)
        armWatchdog()
    }

    private func waitForActivation() {
        guard activationObserver == nil else { return }
        activationObserver = notifications.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.activationObserver {
                    self.notifications.removeObserver(observer)
                    self.activationObserver = nil
                }
                self.request()
            }
        }
    }

    private func armWatchdog() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: Self.transitionTimeout, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.watchdog = nil
                guard !self.isFullScreen else { return }
                NSLog("OmniEmu cabinet: full screen not reached within %.0fs", Self.transitionTimeout)
                self.retryOrGiveUp()
            }
        }
    }

    private func retryOrGiveUp() {
        watchdog?.invalidate()
        watchdog = nil
        failures += 1
        if failures < Self.maxFailures {
            if !app.isActive {
                app.activate()
            }
            request()
        } else {
            NSLog("OmniEmu cabinet: giving up on full screen; leaving cabinet mode")
            cancel()
            onGiveUp?()
        }
    }
}
