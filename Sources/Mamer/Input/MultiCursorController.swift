import Foundation
import AppKit

/// A logical pointer tracked independently from every other pointer.
/// One instance exists per physical HID device (mouse, trackpad, light gun)
/// plus the system cursor (id 0, "System Mouse").
struct CursorState: Identifiable, Sendable {
    let id: UInt64
    let name: String
    /// Normalized position in screen space, origin top-left, 0...1.
    var x: Double
    var y: Double
    /// Bitmask of currently pressed buttons.
    var buttons: UInt32
    /// Set once when a button transitions to pressed; cleared after the
    /// consumer observes it.
    var triggerArmed: Bool
    /// When the armed press happened, in seconds of system uptime (the
    /// input's own timestamp, not when it was polled); nil when unarmed.
    var triggerTime: TimeInterval?
    /// Player number read from the gun's own switch (1 or 2); nil until
    /// classified.
    var player: Int?

    init(id: UInt64, name: String, x: Double = 0.5, y: Double = 0.5, buttons: UInt32 = 0, triggerArmed: Bool = false, triggerTime: TimeInterval? = nil, player: Int? = nil) {
        self.id = id
        self.name = name
        self.x = x
        self.y = y
        self.buttons = buttons
        self.triggerArmed = triggerArmed
        self.triggerTime = triggerTime
        self.player = player
    }
}

/// Facade over the multi-cursor pipeline: HID device cursors
/// (`CursorDeviceTracker`), the system cursor (`SystemCursorTracker`),
/// player classification (`GunPlayerClassifier`) and trigger/observer
/// handling (`TriggerBroker`). Consumers keep using this type's stable
/// API while the collaborators own their parts.
@MainActor
final class MultiCursorController {
    private let deviceTracker: CursorDeviceTracker
    private let systemTracker: SystemCursorTracker
    private let triggerBroker = TriggerBroker()

    /// Cursor state snapshots, updated on input. Keys are device ids.
    private(set) var cursors: [CursorState] = []

    /// Gun lifecycle and trigger events, forwarded from the device tracker
    /// for subsystems that act on physical guns (LED display).
    var onGunAttached: ((GunAttachEvent) -> Void)?
    var onGunDetached: ((GunDetachEvent) -> Void)?
    var onGunTriggerPressed: ((GunTriggerEvent) -> Void)?

    init(deviceTracker: CursorDeviceTracker, systemTracker: SystemCursorTracker) {
        self.deviceTracker = deviceTracker
        self.systemTracker = systemTracker
        deviceTracker.onGunAttached = { [weak self] in self?.onGunAttached?($0) }
        deviceTracker.onGunDetached = { [weak self] in self?.onGunDetached?($0) }
        deviceTracker.onGunTriggerPressed = { [weak self] in self?.onGunTriggerPressed?($0) }
        systemTracker.deviceCursorsPresent = { [deviceTracker] in
            !deviceTracker.cursors.isEmpty
        }
        deviceTracker.onCursorsChanged = { [weak self] in
            self?.rebuildCursors()
        }
        systemTracker.onChange = { [weak self] in
            self?.rebuildCursors()
        }
    }

    // MARK: - Observers

    /// Registers for cursor movement/state changes. Multiple consumers can
    /// subscribe without overwriting each other.
    @discardableResult
    func addChangeObserver(_ handler: @escaping () -> Void) -> UUID {
        triggerBroker.addChangeObserver(handler)
    }

    func removeChangeObserver(_ token: UUID) {
        triggerBroker.removeChangeObserver(token)
    }

    /// Registers for gun button presses. Multiple consumers can subscribe
    /// without overwriting each other.
    @discardableResult
    func addTriggerObserver(_ handler: @escaping (CursorState) -> Void) -> UUID {
        triggerBroker.addTriggerObserver(handler)
    }

    func removeTriggerObserver(_ token: UUID) {
        triggerBroker.removeTriggerObserver(token)
    }

    // MARK: - Lifecycle

    /// Owners must call `stop()` before releasing the controller: the HID
    /// callbacks hold unretained contexts, and the device sessions must be
    /// closed while the trackers are still alive.
    func start() {
        deviceTracker.start()
        systemTracker.start()
    }

    func stop() {
        deviceTracker.stop()
        systemTracker.stop()
        cursors = []
    }

    /// Applies the cursor settings, live.
    func configure(pinSystemCursor: Bool, ignoreRealGunPIDs: Bool) {
        deviceTracker.pinSystemCursor = pinSystemCursor
        deviceTracker.setIgnoresRealGuns(ignoreRealGunPIDs)
    }

    // MARK: - Cabinet integration

    /// Cabinet window the system cursor is mapped against. When set, cursor
    /// positions are normalized in the window's coordinate space so the
    /// overlay matches the OS pointer regardless of window position.
    weak var systemCursorWindow: NSWindow? {
        get { systemTracker.window }
        set { systemTracker.window = newValue }
    }

    /// Recomputes the system cursor position now; called when the cabinet
    /// enters so the crosshair is correct before the first mouse move.
    func refreshSystemCursor() {
        systemTracker.refresh()
    }

    /// Discards trigger presses accumulated while no consumer was polling
    /// (outside cabinet mode). Without this, the press that enters cabinet
    /// mode — or any earlier click or gun pull — is consumed by the first
    /// `pollTriggers` after entry and launches the game under the cursor.
    func clearArmedTriggers() {
        systemTracker.clearArmed()
        deviceTracker.clearArmedTriggers()
        rebuildCursors()
    }

    /// Consumes any armed triggers, calling the handler for each. The
    /// snapshot is committed before any handler runs: a handler (e.g.
    /// calibration finishing into cabinet mode) can rebuild the cursors
    /// array, so no exclusive access may be held across the callbacks.
    func pollTriggers() {
        let (snapshot, triggers) = triggerBroker.consumeArmed(
            from: cursors,
            disarmSystem: { [systemTracker] in systemTracker.disarm() },
            disarmDevice: { [deviceTracker] in deviceTracker.disarmTrigger(id: $0) }
        )
        cursors = snapshot
        for trigger in triggers {
            triggerBroker.notifyTrigger(trigger)
        }
    }

    // MARK: - Snapshot

    /// Merges the device cursors with the System Mouse. An absolute-mouse
    /// gun drives the OS cursor too, so with device cursors present the
    /// System Mouse is only a duplicate — often offset from the gun's own
    /// position because macOS maps the merged pointer slightly differently.
    /// Hide it entirely: real mouse users still see it when no device
    /// cursors exist.
    private func rebuildCursors() {
        var snapshot = deviceTracker.cursors
        if snapshot.isEmpty, let system = systemTracker.cursorState {
            snapshot.append(system)
        }
        cursors = snapshot
        triggerBroker.notifyChange()
    }
}
