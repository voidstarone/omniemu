import AppKit

/// Reads one movement or button of the mouse for a binding. The mouse also
/// works the window, so it is read only when asked, never as other pads are.
@MainActor
protocol MouseCapture: AnyObject {
    /// Called once per `start`, with nil when nothing was read.
    var onEnd: ((MouseInput?) -> Void)? { get set }
    func start(in window: NSWindow?)
    func stop()
}

/// Holds the pointer still and keeps its events from the window until the
/// player has moved or pressed something, or Esc.
@MainActor
final class MouseCaptureImpl: MouseCapture {
    var onEnd: ((MouseInput?) -> Void)?

    private static let escape: UInt16 = 53
    private static let events: NSEvent.EventTypeMask = [
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .keyDown,
    ]

    private var eventMonitor: Any?
    private weak var window: NSWindow?
    private var tracker = MouseMotionTracker()
    /// A button counts once let go, or its release would reach the window.
    private var pressed: Int?

    func start(in window: NSWindow?) {
        guard eventMonitor == nil else { return }
        tracker = MouseMotionTracker()
        pressed = nil
        self.window = window
        window?.acceptsMouseMovedEvents = true
        CGAssociateMouseAndMouseCursorPosition(0)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.events) { [weak self] event in
            MainActor.assumeIsolated { self?.take(event) }
            return nil
        }
    }

    func stop() { end(with: nil) }

    private func end(with input: MouseInput?) {
        guard let eventMonitor else { return }
        NSEvent.removeMonitor(eventMonitor)
        self.eventMonitor = nil
        window?.acceptsMouseMovedEvents = false
        CGAssociateMouseAndMouseCursorPosition(1)
        onEnd?(input)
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
            guard pressed == nil, let motion = tracker.move(x: event.deltaX, y: event.deltaY) else { return }
            end(with: motion)
        }
    }
}
