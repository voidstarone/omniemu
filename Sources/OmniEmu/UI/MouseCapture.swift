import AppKit

/// Reads one movement or button of the mouse for a binding. The mouse also
/// works the window, so buttons are read only when asked, never as other pads'
/// are.
@MainActor
protocol MouseCapture: AnyObject {
    /// Called once per `start` or `listen`, with nil when nothing was read.
    var onEnd: ((MouseInput?) -> Void)? { get set }
    func start(in window: NSWindow?)
    /// Reads a clear movement only, while the mouse goes on working the window.
    func listen(in window: NSWindow?)
    func stop()
}

/// `start` holds the pointer still and keeps its events from the window until
/// the player has moved or pressed something, or Esc.
@MainActor
final class MouseCaptureImpl: MouseCapture {
    var onEnd: ((MouseInput?) -> Void)?

    private static let escape: UInt16 = 53
    private static let events: NSEvent.EventTypeMask = [
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .keyDown,
    ]

    /// How long the mouse rests between two movements that are meant apart.
    private static let pause: TimeInterval = 0.25

    private var eventMonitor: Any?
    private var holdsPointer = false
    /// When the mouse last moved while it was read.
    private var lastMove: TimeInterval?
    /// The movement that set the last input goes on, and must not set the next.
    private var isSettling = false
    private weak var window: NSWindow?
    private var tracker = MouseMotionTracker()
    /// A button counts once let go, or its release would reach the window.
    private var pressed: Int?

    func start(in window: NSWindow?) {
        guard !holdsPointer else { return }
        read(Self.events, in: window, isShared: false) { [weak self] in self?.take($0) }
        holdsPointer = true
        CGAssociateMouseAndMouseCursorPosition(0)
    }

    func listen(in window: NSWindow?) {
        guard !holdsPointer else { return }
        isSettling = lastMove != nil
        read(.mouseMoved, in: window, isShared: true) { [weak self] in self?.follow($0) }
    }

    /// Takes over from what was read before, which reports nothing any more.
    /// - Parameter isShared: the window gets the events too.
    private func read(
        _ events: NSEvent.EventTypeMask, in window: NSWindow?, isShared: Bool, handler: @escaping @MainActor (NSEvent) -> Void
    ) {
        release()
        tracker = MouseMotionTracker()
        pressed = nil
        self.window = window
        window?.acceptsMouseMovedEvents = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { event in
            MainActor.assumeIsolated { handler(event) }
            return isShared ? event : nil
        }
    }

    func stop() { end(with: nil) }

    private func end(with input: MouseInput?) {
        guard eventMonitor != nil else { return }
        release()
        onEnd?(input)
    }

    private func release() {
        guard let eventMonitor else { return }
        NSEvent.removeMonitor(eventMonitor)
        self.eventMonitor = nil
        window?.acceptsMouseMovedEvents = false
        if holdsPointer { CGAssociateMouseAndMouseCursorPosition(1) }
        holdsPointer = false
    }

    private func follow(_ event: NSEvent) {
        guard event.window === window else { return }
        let rested = event.timestamp - (lastMove ?? -.infinity) >= Self.pause
        lastMove = event.timestamp
        if rested { isSettling = false }
        guard !isSettling, let motion = tracker.move(x: event.deltaX, y: event.deltaY) else { return }
        end(with: motion)
    }

    private func take(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            if event.keyCode == Self.escape { end(with: nil) }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            pressed = pressed ?? event.buttonNumber
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if event.buttonNumber == pressed { end(with: .button(event.buttonNumber)) }
        default:
            lastMove = event.timestamp
            guard pressed == nil, let motion = tracker.move(x: event.deltaX, y: event.deltaY) else { return }
            end(with: motion)
        }
    }
}
