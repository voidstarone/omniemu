import AppKit

/// Main window: hosts the library browser, provides the cabinet toggle
/// through the responder chain (menu item and button).
@MainActor
final class MainWindowController: NSWindowController {
    var onCabinetToggle: (() -> Void)?
    private let toolbar: LibraryToolbar

    init(libraryVC: LibraryViewController) {
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OmniEmu"
        window.minSize = NSSize(width: 900, height: 620)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.center()
        window.contentViewController = libraryVC
        window.backNavigation = libraryVC
        toolbar = LibraryToolbar(library: libraryVC)
        window.toolbar = toolbar.toolbar
        window.toolbarStyle = .unified
        super.init(window: window)
        window.onEnterFullScreen = { [weak self] in
            self?.onCabinetToggle?()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    @objc func toggleCabinet(_ sender: Any?) {
        onCabinetToggle?()
    }
}

/// The library window. Its full screen is cabinet mode: the full-screen
/// button, View > Enter Full Screen and Control-Command-F enter the cabinet
/// instead of stretching the library over the screen.
@MainActor
final class MainWindow: NSWindow {
    var onEnterFullScreen: (() -> Void)?
    weak var backNavigation: BackNavigating?
    private var backGesture = BackGesture()

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let backNavigation, backNavigation.canGoBack, attachedSheet == nil,
           BackGesture.isBackKey(event, firstResponder: firstResponder) {
            backNavigation.goBack()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Swipes are caught here because the page's scroll views keep them.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let backNavigation, backNavigation.canGoBack, attachedSheet == nil,
           backGesture.track(event, over: contentView?.superview?.hitTest(event.locationInWindow), goBack: { [weak backNavigation] in
               backNavigation?.goBack()
           }) {
            return
        }
        super.sendEvent(event)
    }

    override func toggleFullScreen(_ sender: Any?) {
        guard !styleMask.contains(.fullScreen), let onEnterFullScreen else {
            super.toggleFullScreen(sender)
            return
        }
        onEnterFullScreen()
    }
}
