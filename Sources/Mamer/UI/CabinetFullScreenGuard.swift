import AppKit

/// Keeps the cabinet window from ever showing outside its own full-screen
/// Space. The window stays transparent until the full-screen transition
/// starts; the request waits for the app to become active (AppKit ignores
/// `toggleFullScreen` for an inactive app, e.g. while Mamer is still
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
    private let isAppActive: @MainActor () -> Bool
    private let activateApp: @MainActor () -> Void
    private var failures = 0
    private var watchdog: Timer?
    private var activationObserver: NSObjectProtocol?
    /// Called when full screen could not be reached; the owner leaves
    /// cabinet mode.
    var onGiveUp: (() -> Void)?

    /// `isAppActive` and `activateApp` default to `NSApp`.
    init(
        window: NSWindow,
        isAppActive: (@MainActor () -> Bool)? = nil,
        activateApp: (@MainActor () -> Void)? = nil
    ) {
        self.window = window
        self.isAppActive = isAppActive ?? { NSApp.isActive }
        self.activateApp = activateApp ?? { NSApp.activate(ignoringOtherApps: true) }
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
            NotificationCenter.default.removeObserver(activationObserver)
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
        NSLog("Mamer cabinet: full-screen transition failed")
        retryOrGiveUp()
    }

    // MARK: - Requesting

    private func request() {
        guard !isFullScreen else {
            window?.alphaValue = 1
            return
        }
        guard isAppActive() else {
            // Ask once the app is frontmost; the watchdog still bounds
            // the wait.
            waitForActivation()
            armWatchdog()
            return
        }
        NSLog("Mamer cabinet: requesting full screen (failures so far %d)", failures)
        window?.toggleFullScreen(nil)
        armWatchdog()
    }

    private func waitForActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.activationObserver {
                    NotificationCenter.default.removeObserver(observer)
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
                NSLog("Mamer cabinet: full screen not reached within %.0fs", Self.transitionTimeout)
                self.retryOrGiveUp()
            }
        }
    }

    private func retryOrGiveUp() {
        watchdog?.invalidate()
        watchdog = nil
        failures += 1
        if failures < Self.maxFailures {
            if !isAppActive() {
                activateApp()
            }
            request()
        } else {
            NSLog("Mamer cabinet: giving up on full screen; leaving cabinet mode")
            cancel()
            onGiveUp?()
        }
    }
}
