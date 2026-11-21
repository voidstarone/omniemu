import AppKit

/// Main window: hosts the library browser, provides the cabinet toggle
/// through the responder chain (menu item and button).
@MainActor
final class MainWindowController: NSWindowController {
    var onCabinetToggle: (() -> Void)?

    init(libraryVC: LibraryViewController) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mamer"
        window.minSize = NSSize(width: 900, height: 620)
        window.center()
        window.contentViewController = libraryVC
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    @objc func toggleCabinet(_ sender: Any?) {
        onCabinetToggle?()
    }
}
