import AppKit

/// Tells why a game did not start. Goes away by itself: a cabinet may have
/// nothing to click it away with.
@MainActor
struct LaunchFailureNotice {
    private static let duration: TimeInterval = 15

    let app: NSApplication

    func show(title: String, reason: String) {
        app.setActivationPolicy(.regular)
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(title)” could not start")
        alert.informativeText = reason
        let timer = Timer(timeInterval: Self.duration, repeats: false) { [app] _ in
            MainActor.assumeIsolated { app.abortModal() }
        }
        RunLoop.main.add(timer, forMode: .common)
        app.activate(ignoringOtherApps: true)
        alert.runModal()
        timer.invalidate()
    }
}
