import Foundation
import AppKit

/// Tracks the macOS system cursor via NSEvent, separate from the HID
/// device cursors. The System Mouse is always cursor id 0. Mouse events
/// only reach windows that accept them, which the cabinet window does.
@MainActor
final class SystemCursorTracker {
    /// Cabinet window the system cursor is mapped against. When set,
    /// cursor positions are normalized in the window's coordinate space
    /// so the overlay matches the OS pointer regardless of window position.
    weak var window: NSWindow?
    /// Set by the owner: genuine mouse clicks only arm when no device
    /// cursor exists. With device cursors attached, macOS synthesizes
    /// every gun pull as an OS click at the merged pointer position;
    /// arming the System Mouse would fire a duplicate (or, with two guns,
    /// a phantom shot at the last-moved gun's aim point).
    var deviceCursorsPresent: () -> Bool = { false }
    /// Fired whenever the System Mouse snapshot changed.
    var onChange: (() -> Void)?

    private var monitor: Any?
    private var position: (x: Double, y: Double) = (0.5, 0.5)
    private var buttons: UInt32 = 0
    private var armed = false
    /// Event timestamp of the click that armed the trigger.
    private var armedTime: TimeInterval?
    private var active = false
    private var didLogPosition = false

    /// The System Mouse snapshot; nil until a mouse event marks it active.
    var cursorState: CursorState? {
        guard active else { return nil }
        return CursorState(id: 0, name: "System Mouse", x: position.x, y: position.y,
                           buttons: buttons, triggerArmed: armed,
                           triggerTime: armed ? armedTime : nil)
    }

    func start() {
        guard monitor == nil else { return }
        // Buttons ride the same monitor so a mouse click behaves like a
        // gun trigger.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp,
        ]) { [weak self] event in
            guard let self else { return event }
            Task { @MainActor in
                // Absolute-mouse guns reveal the OS cursor on every report,
                // undoing the cabinet's NSCursor.hide(); re-assert while the
                // cabinet window is active.
                if self.window != nil {
                    NSCursor.hide()
                }
                switch event.type {
                case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                    self.updatePosition()
                case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                    if self.deviceCursorsPresent() == false {
                        self.buttons |= 1 << UInt32(event.buttonNumber)
                        self.armed = true
                        self.armedTime = event.timestamp
                    }
                    self.updatePosition()
                case .leftMouseUp, .rightMouseUp, .otherMouseUp:
                    self.buttons &= ~(1 << UInt32(event.buttonNumber))
                    self.updatePosition()
                default:
                    break
                }
            }
            return event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        active = false
        armed = false
        buttons = 0
        position = (0.5, 0.5)
    }

    /// Recomputes the position now; called when the cabinet enters so the
    /// crosshair is correct before the first mouse move.
    func refresh() {
        updatePosition()
    }

    /// Discards trigger presses accumulated while no consumer was polling.
    /// The same operation as `disarm()`; the separate name keeps the call
    /// site's intent readable.
    func clearArmed() {
        disarm()
    }

    /// Consumes the armed flag after `pollTriggers` delivered the state.
    func disarm() {
        armed = false
    }

    private func updatePosition() {
        let p = NSEvent.mouseLocation
        active = true
        if let window {
            // Window-relative: the overlay lives in the cabinet window, so
            // the cursor must be mapped against the window even while it is
            // not exactly the screen (fullscreen transition, menu-bar shift).
            let local = window.convertPoint(fromScreen: p)
            position = (
                x: Swift.min(Swift.max(local.x / window.frame.width, 0), 1),
                y: 1 - Swift.min(Swift.max(local.y / window.frame.height, 0), 1)
            )
        } else if let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) })
            ?? NSScreen.screens.first {
            // No cabinet window: normalize against the screen the pointer is on.
            position = (
                x: Swift.min(Swift.max((p.x - screen.frame.minX) / screen.frame.width, 0), 1),
                y: Swift.min(Swift.max((screen.frame.maxY - p.y) / screen.frame.height, 0), 1)
            )
        } else {
            return
        }
        if !didLogPosition {
            didLogPosition = true
            NSLog("Mamer system cursor: p=(%.0f, %.0f) window=%@ -> (%.4f, %.4f)",
                  p.x, p.y, window.map { NSStringFromRect($0.frame) } ?? "none",
                  position.x, position.y)
        }
        onChange?()
    }
}
