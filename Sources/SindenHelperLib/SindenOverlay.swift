import AppKit

/// Command sent from OmniEmu to the Sinden helper process.
public enum SindenCommand: Equatable, Sendable {
    /// Shows the border. When `pid` names the emulator process, the helper
    /// also fits that process's window inside the border.
    case show(thickness: Double, pid: Int32?)
    case hide
    case quit
    /// Posted by the helper once its observer is registered, so OmniEmu can
    /// repeat a show command that raced the helper's launch.
    case ready

    /// Notification name this command travels under.
    public var notificationName: String {
        switch self {
        case .show: return SindenNotificationNames.show
        case .hide: return SindenNotificationNames.hide
        case .quit: return SindenNotificationNames.quit
        case .ready: return SindenNotificationNames.ready
        }
    }

    /// Payload attached to the notification, parsed back by the helper.
    public var userInfo: [String: String] {
        switch self {
        case .show(let thickness, let pid):
            var payload = ["thickness": String(format: "%.4f", thickness)]
            if let pid {
                payload["pid"] = String(pid)
            }
            return payload
        case .hide, .quit, .ready:
            return [:]
        }
    }
}

/// Notification names the Sinden command channel uses.
public enum SindenNotificationNames {
    public static let show = "omniemu.sinden.show"
    public static let hide = "omniemu.sinden.hide"
    public static let quit = "omniemu.sinden.quit"
    public static let ready = "omniemu.sinden.ready"
}

/// Posts Sinden commands over the distributed notification center.
public protocol SindenCommandPosting: Sendable {
    func post(_ command: SindenCommand)
}

public final class SindenNotificationPoster: SindenCommandPosting, @unchecked Sendable {
    private let center: DistributedNotificationCenter

    public init(center: DistributedNotificationCenter) {
        self.center = center
    }

    public func post(_ command: SindenCommand) {
        center.postNotificationName(
            NSNotification.Name(command.notificationName),
            object: nil,
            userInfo: command.userInfo,
            deliverImmediately: true
        )
    }
}

/// Receives Sinden commands from the distributed notification center.
public protocol SindenCommandObserving {
    func start(handler: @escaping @Sendable (SindenCommand) -> Void)
}

public final class SindenNotificationObserver: SindenCommandObserving {
    private let center: DistributedNotificationCenter

    public init(center: DistributedNotificationCenter) {
        self.center = center
    }

    public func start(handler: @escaping @Sendable (SindenCommand) -> Void) {
        center.addObserver(
            forName: NSNotification.Name(SindenNotificationNames.show),
            object: nil,
            queue: .main
        ) { note in
            let thickness = Double(note.userInfo?["thickness"] as? String ?? "") ?? 0
            let pid = Int32(note.userInfo?["pid"] as? String ?? "").map { $0 }
            handler(.show(thickness: thickness, pid: pid))
        }
        center.addObserver(
            forName: NSNotification.Name(SindenNotificationNames.hide),
            object: nil,
            queue: .main
        ) { _ in handler(.hide) }
        center.addObserver(
            forName: NSNotification.Name(SindenNotificationNames.quit),
            object: nil,
            queue: .main
        ) { _ in handler(.quit) }
    }
}

/// Told when a helper starts to listen for commands.
public protocol SindenReadyObserving {
    func start(handler: @escaping @Sendable () -> Void)
}

public final class SindenReadyObserverImpl: SindenReadyObserving {
    private let center: DistributedNotificationCenter

    public init(center: DistributedNotificationCenter) {
        self.center = center
    }

    public func start(handler: @escaping @Sendable () -> Void) {
        center.addObserver(
            forName: NSNotification.Name(SindenNotificationNames.ready), object: nil, queue: .main
        ) { _ in handler() }
    }
}

/// Where the border is drawn; implemented by the panel controller.
@MainActor
public protocol SindenOverlayDisplaying: AnyObject {
    /// Shows the border. `contentFrame` is the game content rect in global
    /// CoreGraphics display coordinates (top-left origin); nil draws border
    /// strips at the screen edges instead of hugging the game window.
    func show(thickness: Double, contentFrame: CGRect?)
    func hide()
}

/// Maps OmniEmu's commands onto the overlay and exits when the OmniEmu process
/// goes away, so a crashed front end never leaves a stray border behind.
@MainActor
public final class SindenHelperService {
    private let display: SindenOverlayDisplaying
    private let observer: SindenCommandObserving
    private let poster: SindenCommandPosting
    private let currentParentPID: () -> Int32
    private let exitProcess: (Int32) -> Void
    private let makeWindowFitter: (Int32, Double) -> SindenWindowFitting?
    private let initialParentPID: Int32
    private var watchdog: Timer?
    private var windowFitter: SindenWindowFitting?
    /// Last show command, kept so the hotkey toggle can restore the border.
    private var lastShow: (thickness: Double, pid: Int32?)?
    /// True while the user dismissed the border with the hotkey.
    private var dismissed = false

    public init(
        display: SindenOverlayDisplaying,
        observer: SindenCommandObserving,
        poster: SindenCommandPosting,
        currentParentPID: @escaping () -> Int32,
        exitProcess: @escaping (Int32) -> Void,
        makeWindowFitter: @escaping (Int32, Double) -> SindenWindowFitting?
    ) {
        self.display = display
        self.observer = observer
        self.poster = poster
        self.currentParentPID = currentParentPID
        self.exitProcess = exitProcess
        self.makeWindowFitter = makeWindowFitter
        self.initialParentPID = currentParentPID()
    }

    public func start() {
        observer.start { [weak self] command in
            Task { @MainActor [weak self] in
                self?.handle(command)
            }
        }
        // Tell OmniEmu the observer is live: a show command posted while the
        // helper was still launching was dropped, and OmniEmu repeats it on
        // this signal.
        poster.post(.ready)
        // Re-parenting to launchd (pid 1) means OmniEmu died; clean up and
        // leave so the border never outlives the front end.
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.currentParentPID() != self.initialParentPID else { return }
                self.shutdown()
            }
        }
    }

    func handle(_ command: SindenCommand) {
        switch command {
        case .show(let thickness, let pid):
            dismissed = false
            lastShow = (thickness, pid)
            // Stop any old fitter first: its 0.5s refit timer must never
            // keep adjusting the previous game's window after a show that
            // carries no pid (border-only preview).
            windowFitter?.stop()
            windowFitter = nil
            display.show(thickness: thickness, contentFrame: nil)
            if let pid {
                let fitter = makeWindowFitter(pid, thickness)
                fitter?.onWindowFitted = { [weak self] contentFrame in
                    self?.display.show(thickness: thickness, contentFrame: contentFrame)
                }
                fitter?.start()
                windowFitter = fitter
            }
        case .hide:
            dismissed = false
            lastShow = nil
            windowFitter?.stop()
            windowFitter = nil
            display.hide()
        case .quit:
            shutdown()
        case .ready:
            break // helper -> OmniEmu signal; never observed here
        }
    }

    /// Hotkey toggle: hides the border and stops window fitting so the
    /// desktop and emulator controls are fully usable; toggling again
    /// restores the border and refits the game window.
    public func toggleDismissed() {
        if dismissed {
            dismissed = false
            if let (thickness, pid) = lastShow {
                handle(.show(thickness: thickness, pid: pid))
            }
        } else {
            dismissed = true
            windowFitter?.stop()
            display.hide()
        }
    }

    private func shutdown() {
        watchdog?.invalidate()
        windowFitter?.stop()
        windowFitter = nil
        display.hide()
        exitProcess(0)
    }
}

/// Geometry for the Sinden tracking border: four white strips. Without a
/// content frame the strips sit at the screen edges; with one they hug the
/// game content rectangle so the window chrome (title bar) above the game
/// is covered by the top strip. Pure value math so unit tests need no
/// AppKit state.
public struct SindenOverlayLayout {
    /// Screen size in points.
    public let size: CGSize
    /// Strip thickness in points.
    public let thickness: CGFloat
    /// Game content rect in CoreGraphics screen-local coordinates (origin
    /// top-left of the screen); nil means the game fills the screen edges.
    public let contentFrame: CGRect?

    public init(size: CGSize, thickness: CGFloat, contentFrame: CGRect? = nil) {
        self.size = size
        self.thickness = thickness
        self.contentFrame = contentFrame
    }

    /// Frame strips in view coordinates (origin bottom-left): top, bottom,
    /// left, right.
    public var strips: [CGRect] {
        let w = size.width
        let h = size.height
        let t = thickness
        guard let content = contentFrame else {
            return [
                CGRect(x: 0, y: h - t, width: w, height: t),
                CGRect(x: 0, y: 0, width: w, height: t),
                CGRect(x: 0, y: 0, width: t, height: h),
                CGRect(x: w - t, y: 0, width: t, height: h),
            ]
        }
        // Convert the content rect to view coordinates (bottom-left origin).
        let contentTopCG = content.minY
        let contentBottomCG = content.maxY
        // Top strip covers everything above the content (window chrome).
        let topStrip = CGRect(x: 0, y: h - contentTopCG, width: w, height: contentTopCG)
        let bottomStrip = CGRect(x: 0, y: 0, width: w, height: h - contentBottomCG)
        return [
            topStrip,
            bottomStrip,
            CGRect(x: 0, y: 0, width: t, height: h),
            CGRect(x: w - t, y: 0, width: t, height: h),
        ]
    }

    /// True when the panel should paint the whole screen black behind the
    /// strips, hiding the desktop, dock and menu bar around the game window.
    public var fillsBackdrop: Bool { contentFrame != nil }

    /// The content rect converted to view coordinates (bottom-left origin),
    /// used to punch the game-shaped hole in the backdrop fill.
    public var contentRectInView: CGRect? {
        guard let contentFrame else { return nil }
        return CGRect(
            x: contentFrame.minX,
            y: size.height - contentFrame.maxY,
            width: contentFrame.width,
            height: contentFrame.height
        )
    }

    /// Thickness for a screen given the configured fraction (of the screen
    /// height), matching the `borderThickness` config semantics.
    public static func thickness(screenSize: CGSize, fraction: Double) -> CGFloat {
        CGFloat(fraction) * screenSize.height
    }
}

/// Draws the white strips that make up the Sinden tracking border.
final class SindenOverlayView: NSView {
    var thickness: CGFloat = 0 {
        didSet { needsDisplay = true }
    }
    /// Game content rect in CoreGraphics screen-local coordinates (top-left
    /// origin); nil draws strips at the screen edges.
    var contentFrame: CGRect? {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard thickness > 0 else { return }
        let layout = SindenOverlayLayout(size: bounds.size, thickness: thickness, contentFrame: contentFrame)
        if layout.fillsBackdrop, let hole = layout.contentRectInView {
            // Hide the desktop, dock and menu bar behind the border while
            // leaving the game-shaped hole clear, so the only things
            // visible around the game are the white frame.
            let path = NSBezierPath(rect: bounds)
            path.appendRect(hole)
            path.windingRule = .evenOdd
            NSColor.black.setFill()
            path.fill()
        }
        NSColor.white.setFill()
        for strip in layout.strips {
            strip.fill()
        }
    }
}

/// Borderless, click-through panels drawn above everything else, one per
/// screen, showing the white Sinden tracking border while a light gun game
/// runs. Works for every emulator backend because the border lives in a
/// separate helper process, not in the emulator's artwork pipeline.
@MainActor
public final class SindenOverlayController: SindenOverlayDisplaying {
    /// Fraction of the screen height used as strip thickness on each side.
    private var thicknessFraction: Double
    private var panels: [NSWindow] = []
    private var isShowing = false

    public init(thicknessFraction: Double = 0.02) {
        self.thicknessFraction = thicknessFraction
    }

    public func show(thickness: Double, contentFrame: CGRect? = nil) {
        thicknessFraction = thickness
        let screens = NSScreen.screens
        if isShowing, panels.count == screens.count {
            updatePanels(contentFrame: contentFrame)
            return
        }
        hide()

        panels = screens.map { screen in
            let view = SindenOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.thickness = SindenOverlayLayout.thickness(screenSize: screen.frame.size, fraction: thicknessFraction)
            view.contentFrame = self.contentFrame(on: screen, globalFrame: contentFrame)

            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .screenSaver
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            // Follow the game into its own Space if the emulator ignores the
            // SDL hint that keeps fullscreen on the current desktop.
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = view
            panel.orderFrontRegardless()
            return panel
        }
        isShowing = true
    }

    /// Converts a global CoreGraphics frame (top-left origin) to screen-local
    /// coordinates for `screen`, or nil when the frame is not on it.
    private func contentFrame(on screen: NSScreen, globalFrame: CGRect?) -> CGRect? {
        guard let globalFrame else { return nil }
        // CGWindowList coordinates are relative to the primary display's
        // top-left corner; NSScreen frames share a global bottom-left space.
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let nsRect = CGRect(
            x: globalFrame.minX,
            y: primaryHeight - globalFrame.maxY,
            width: globalFrame.width,
            height: globalFrame.height
        )
        let screenFrame = screen.frame
        guard screenFrame.intersects(nsRect) else { return nil }
        return CGRect(
            x: nsRect.minX - screenFrame.minX,
            y: nsRect.minY - screenFrame.minY,
            width: nsRect.width,
            height: nsRect.height
        )
    }

    private func updatePanels(contentFrame: CGRect?) {
        for panel in panels {
            guard let view = panel.contentView as? SindenOverlayView else { continue }
            view.thickness = SindenOverlayLayout.thickness(
                screenSize: panel.screen?.frame.size ?? panel.frame.size,
                fraction: thicknessFraction
            )
            view.contentFrame = self.contentFrame(on: panel.screen ?? NSScreen.main!, globalFrame: contentFrame)
        }
    }

    public func hide() {
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels = []
        isShowing = false
    }
}
