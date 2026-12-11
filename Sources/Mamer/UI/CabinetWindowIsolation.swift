import AppKit

/// Keeps cabinet mode the only Mamer window on screen: hides every other
/// visible window on entry and brings the same windows back on exit.
@MainActor
final class CabinetWindowIsolation {
    private let visibleWindows: @MainActor () -> [NSWindow]
    private var hiddenWindows: [NSWindow] = []

    init(visibleWindows: @escaping @MainActor () -> [NSWindow] = CabinetWindowIsolation.appVisibleWindows) {
        self.visibleWindows = visibleWindows
    }

    static func appVisibleWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible }
    }

    func hideAll(except cabinetWindow: NSWindow?) {
        let others = visibleWindows().filter { $0 !== cabinetWindow && !hiddenWindows.contains($0) }
        for window in others {
            window.orderOut(nil)
        }
        hiddenWindows.append(contentsOf: others)
    }

    func restore() {
        let windows = hiddenWindows
        hiddenWindows.removeAll()
        for window in windows {
            window.orderFront(nil)
        }
    }
}
