import AppKit

/// Main window: hosts the library browser, provides the cabinet toggle
/// through the responder chain (menu item and button) and decides what the
/// window's full screen is.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    var onCabinetToggle: (() -> Void)?
    /// Full screen is cabinet mode when there is one, and otherwise the
    /// library over the whole screen.
    var offersCabinetMode = false {
        didSet {
            guard offersCabinetMode != oldValue else { return }
            followCabinetMode()
        }
    }
    private let mainWindow: MainWindow
    private var afterFullScreen: (() -> Void)?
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
        mainWindow = window
        toolbar = LibraryToolbar(library: libraryVC)
        window.toolbar = toolbar.toolbar
        window.toolbarStyle = .unified
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    @objc func toggleCabinet(_ sender: Any?) {
        onCabinetToggle?()
    }

    /// Runs `work` once the window is out of full screen, at once if it is
    /// not in it. Its Space would stay behind if the window just went.
    func leaveFullScreen(then work: @escaping () -> Void) {
        guard isFullScreen else { return work() }
        afterFullScreen = work
        mainWindow.toggleFullScreen(nil)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        let work = afterFullScreen
        afterFullScreen = nil
        work?()
    }

    var isFullScreen: Bool { mainWindow.styleMask.contains(.fullScreen) }

    private func followCabinetMode() {
        guard offersCabinetMode else {
            mainWindow.onEnterFullScreen = nil
            return
        }
        mainWindow.onEnterFullScreen = { [weak self] in self?.onCabinetToggle?() }
        // The cabinet hides this window, which must not have a Space then.
        leaveFullScreen {}
    }
}

/// The library window. With `onEnterFullScreen` set, the full-screen button,
/// View > Enter Full Screen and Control-Command-F run that instead of
/// stretching the library over the screen.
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
