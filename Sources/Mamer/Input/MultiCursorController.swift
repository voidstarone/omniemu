import Foundation
import AppKit
import IOKit.hid

/// A logical pointer tracked independently from every other pointer.
/// One instance exists per physical HID device (mouse, trackpad, light gun).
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

    init(id: UInt64, name: String, x: Double = 0.5, y: Double = 0.5, buttons: UInt32 = 0, triggerArmed: Bool = false) {
        self.id = id
        self.name = name
        self.x = x
        self.y = y
        self.buttons = buttons
        self.triggerArmed = triggerArmed
    }
}

/// Enumerates every USB/HID pointer device (mice, light guns presenting as
/// mice or joysticks) and tracks a cursor per device via IOKit HID Manager.
/// The macOS system cursor is tracked separately via NSEvent and is always
/// device "System Mouse" when present.
@MainActor
final class MultiCursorController {
    private final class DeviceRecord {
        let device: IOHIDDevice
        let id: UInt64
        let name: String
        var xElement: IOHIDElement?
        var yElement: IOHIDElement?
        var buttonElements: [IOHIDElement] = []
        /// Cookies of the elements registered above. Cookies are unique per
        /// device, not globally, so routing is scoped to this record instead
        /// of a process-wide map (two identical guns share cookie values).
        var elementCookies: Set<UInt32> = []
        var x: Double = 0.5
        var y: Double = 0.5
        var buttons: UInt32 = 0
        var previousButtons: UInt32 = 0
        /// Set on a press and consumed by `pollTriggers`; kept on the record so
        /// axis/mouse updates between frames cannot clear it.
        var triggerArmed = false
        /// Relative-mode devices (mice) report deltas; absolute devices (guns)
        /// report positions. Heuristic: large logical range means absolute.
        var xAbsolute: Bool = true
        var yAbsolute: Bool = true

        init(device: IOHIDDevice, id: UInt64, name: String) {
            self.device = device
            self.id = id
            self.name = name
        }
    }

    private var manager: IOHIDManager?
    private var devices: [UInt64: DeviceRecord] = [:]
    private var systemCursorActive = false
    private var localMouseMonitor: Any?

    /// Cursor state snapshots, updated on input. Keys are device ids.
    private(set) var cursors: [CursorState] = []
    private var changeObservers = ObserverRegistry<Void>()
    private var triggerObservers = ObserverRegistry<CursorState>()

    /// Registers for cursor movement/state changes. Multiple consumers can
    /// subscribe without overwriting each other.
    @discardableResult
    func addChangeObserver(_ handler: @escaping () -> Void) -> UUID {
        changeObservers.add(handler)
    }

    func removeChangeObserver(_ token: UUID) {
        changeObservers.remove(token)
    }

    /// Registers for gun button presses. Multiple consumers can subscribe
    /// without overwriting each other.
    @discardableResult
    func addTriggerObserver(_ handler: @escaping (CursorState) -> Void) -> UUID {
        triggerObservers.add(handler)
    }

    func removeTriggerObserver(_ token: UUID) {
        triggerObservers.remove(token)
    }

    private func notifyChangeObservers() {
        changeObservers.notify(())
    }

    private func notifyTriggerObservers(_ state: CursorState) {
        triggerObservers.notify(state)
    }

    // MARK: - Lifecycle

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        // Match every Generic Desktop device, then filter to those with
        // pointer axes. Catches mice, trackpads, guns (mouse-like and
        // joystick-like), without matching keyboards.
        let match: [String: Any] = [kIOHIDDeviceUsagePageKey: 0x01]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()

        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let controller = Unmanaged<MultiCursorController>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in controller.addDevice(device) }
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let controller = Unmanaged<MultiCursorController>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in controller.removeDevice(device) }
        }, context)

        IOHIDManagerRegisterInputValueCallback(mgr, { ctx, _, _, value in
            guard let ctx else { return }
            let controller = Unmanaged<MultiCursorController>.fromOpaque(ctx).takeUnretainedValue()
            // IOHIDValue is only valid for the duration of the callback, so
            // copy the fields before hopping to the main actor.
            let element = IOHIDValueGetElement(value)
            let cookie = IOHIDElementGetCookie(element)
            let usagePage = IOHIDElementGetUsagePage(element)
            let usage = IOHIDElementGetUsage(element)
            let intValue = IOHIDValueGetIntegerValue(value)
            Task { @MainActor in
                controller.handleValue(cookie: cookie, usagePage: usagePage, usage: usage, intValue: intValue)
            }
        }, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = mgr

        // System mouse tracked via NSEvent so the local pointer keeps its
        // cursor in cabinet mode even if the OS hides the hardware cursor.
        // Buttons ride the same monitor so a mouse click behaves like a gun
        // trigger. mouseMoved events only reach windows that accept them,
        // which the cabinet window does.
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp,
        ]) { [weak self] event in
            guard let self else { return event }
            Task { @MainActor in
                switch event.type {
                case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                    self.updateSystemPosition()
                case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                    self.systemCursorButtons |= 1 << UInt32(event.buttonNumber)
                    self.systemCursorArmed = true
                    self.rebuildCursors()
                    self.notifyChangeObservers()
                case .leftMouseUp, .rightMouseUp, .otherMouseUp:
                    self.systemCursorButtons &= ~(1 << UInt32(event.buttonNumber))
                    self.rebuildCursors()
                    self.notifyChangeObservers()
                default:
                    break
                }
            }
            return event
        }
        _ = localMouseMonitor
    }

    func stop() {
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let manager {
            // Drop the unretained context before closing so a callback can
            // never fire against a deallocated controller.
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        // Devices were opened directly, so the manager does not close them.
        for record in devices.values {
            IOHIDDeviceClose(record.device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        devices.removeAll()
        systemCursorActive = false
        systemCursorArmed = false
        systemCursorButtons = 0
        systemCursor = (0.5, 0.5)
        cursors = []
    }

    deinit {
        // The IOHID callbacks hold an unretained context, so they must be
        // torn down before this instance goes away. Controllers are owned by
        // main-actor app objects and released on the main thread.
        MainActor.assumeIsolated { stop() }
    }

    // MARK: - Device attach/detach

    private func addDevice(_ device: IOHIDDevice) {
        guard manager != nil else { return }
        let id = Self.registryID(of: device)
        guard devices[id] == nil else { return }
        // Composite guns expose several HID interfaces (mouse + joystick)
        // for one physical device; each lands here as its own IOHIDDevice.
        // Dedupe by USB location so one gun cannot produce two crosshairs.
        let locationID = Self.locationID(of: device)
        guard locationID == nil || !devices.values.contains(where: { Self.locationID(of: $0.device) == locationID }) else {
            NSLog("Mamer cursor skip (duplicate interface): %@", Self.productName(of: device) ?? "Pointer")
            return
        }

        guard let elements = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] else {
            return
        }

        let record = DeviceRecord(
            device: device,
            id: id,
            name: Self.productName(of: device) ?? "Pointer \(devices.count + 1)"
        )

        for element in elements {
            let usagePage = IOHIDElementGetUsagePage(element)
            let usage = IOHIDElementGetUsage(element)
            if usagePage == 0x01 {
                if usage == 0x30, record.xElement == nil {
                    record.xElement = element
                    record.xAbsolute = Self.isAbsolute(element)
                } else if usage == 0x31, record.yElement == nil {
                    record.yElement = element
                    record.yAbsolute = Self.isAbsolute(element)
                }
            } else if usagePage == 0x09 {
                record.buttonElements.append(element)
            }
        }

        // Only pointer-capable devices get a cursor.
        guard record.xElement != nil || record.yElement != nil else { return }
        // Relative-only pointers (mice) are tracked through the system
        // cursor: raw HID deltas cannot reconstruct an absolute screen
        // position, and the OS already tracks them precisely.
        guard record.xAbsolute || record.yAbsolute else {
            NSLog("Mamer cursor skip (relative-only): %@", record.name)
            return
        }

        let openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openResult == kIOReturnSuccess else {
            NSLog("Cursor device open failed (%#x): %@", openResult, record.name)
            return
        }
        devices[id] = record
        record.elementCookies = Set(record.buttonElements.map { IOHIDElementGetCookie($0) })
        if let x = record.xElement { record.elementCookies.insert(IOHIDElementGetCookie(x)) }
        if let y = record.yElement { record.elementCookies.insert(IOHIDElementGetCookie(y)) }

        rebuildCursors()
        NSLog("Cursor device attached: %@", record.name)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        // Use the ID captured at attach time; re-deriving it could produce a
        // different random fallback and leave the record behind forever.
        guard let id = devices.first(where: { $0.value.device === device })?.key,
              let record = devices.removeValue(forKey: id) else { return }
        IOHIDDeviceClose(record.device, IOOptionBits(kIOHIDOptionsTypeNone))
        rebuildCursors()
        NSLog("Cursor device removed: %@", record.name)
    }

    // MARK: - Input handling

    private func handleValue(cookie: UInt32, usagePage: UInt32, usage: UInt32, intValue: Int) {
        // Cookies repeat across devices; find the owning record by its own
        // element set instead of a global cookie map.
        guard let record = devices.values.first(where: { $0.elementCookies.contains(cookie) }) else { return }

        if usagePage == 0x01, usage == 0x30, let element = record.xElement {
            applyAxis(value: intValue, element: element, absolute: record.xAbsolute, to: &record.x, invert: false)
        } else if usagePage == 0x01, usage == 0x31, let element = record.yElement {
            applyAxis(value: intValue, element: element, absolute: record.yAbsolute, to: &record.y, invert: true)
        } else if usagePage == 0x09, usage >= 1, usage <= 32 {
            // Edge detection: previousButtons must reflect state before this event.
            record.previousButtons = record.buttons
            let bit: UInt32 = 1 << (usage - 1)
            if intValue != 0 {
                record.buttons |= bit
            } else {
                record.buttons &= ~bit
            }
        }
        rebuildCursors()
        notifyChangeObservers()
    }

    /// Normalized positions use top-left origin. HID relative deltas are
    /// bottom-up (positive Y = up), so Y deltas are inverted.
    private func applyAxis(value: Int, element: IOHIDElement, absolute: Bool, to position: inout Double, invert: Bool) {
        let logicalMin = Double(IOHIDElementGetLogicalMin(element))
        let logicalMax = Double(IOHIDElementGetLogicalMax(element))
        guard logicalMax > logicalMin else { return }
        if absolute {
            // Absolute devices (light guns, touchscreens) report top-left origin.
            position = (Double(value) - logicalMin) / (logicalMax - logicalMin)
        } else {
            let range = logicalMax - logicalMin
            let scale = range > 0 ? 0.004 / range : 0.001
            position += Double(value) * scale * (invert ? -1 : 1)
        }
        position = Swift.min(Swift.max(position, 0), 1)
    }

    private func updateSystemPosition() {
        let p = NSEvent.mouseLocation
        systemCursorActive = true
        if let window = systemCursorWindow {
            // Window-relative: the overlay lives in the cabinet window, so
            // the cursor must be mapped against the window even while it is
            // not exactly the screen (fullscreen transition, menu-bar shift).
            let local = window.convertPoint(fromScreen: p)
            systemCursor = (
                x: Swift.min(Swift.max(local.x / window.frame.width, 0), 1),
                y: 1 - Swift.min(Swift.max(local.y / window.frame.height, 0), 1)
            )
        } else if let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) })
            ?? NSScreen.screens.first {
            // No cabinet window: normalize against the screen the pointer is on.
            systemCursor = (
                x: Swift.min(Swift.max((p.x - screen.frame.minX) / screen.frame.width, 0), 1),
                y: Swift.min(Swift.max((screen.frame.maxY - p.y) / screen.frame.height, 0), 1)
            )
        } else {
            return
        }
        if !didLogSystemPosition {
            didLogSystemPosition = true
            NSLog("Mamer system cursor: p=(%.0f, %.0f) window=%@ -> (%.4f, %.4f)",
                  p.x, p.y, systemCursorWindow.map { NSStringFromRect($0.frame) } ?? "none",
                  systemCursor.x, systemCursor.y)
        }
        rebuildCursors()
        notifyChangeObservers()
    }

    private var didLogSystemPosition = false

    /// Cabinet window the system cursor is mapped against. When set, cursor
    /// positions are normalized in the window's coordinate space so the
    /// overlay matches the OS pointer regardless of window position.
    weak var systemCursorWindow: NSWindow?

    /// Recomputes the system cursor position now; called when the cabinet
    /// enters so the crosshair is correct before the first mouse move.
    func refreshSystemCursor() {
        updateSystemPosition()
    }

    private var systemCursor: (x: Double, y: Double) = (0.5, 0.5)
    private var systemCursorButtons: UInt32 = 0
    private var systemCursorArmed = false

    // MARK: - Snapshot

    private func rebuildCursors() {
        var snapshot: [CursorState] = []
        for record in devices.values.sorted(by: { $0.id < $1.id }) {
            let pressed = record.buttons & ~record.previousButtons
            if pressed != 0 {
                record.triggerArmed = true
                record.previousButtons = record.buttons
            }
            snapshot.append(CursorState(id: record.id, name: record.name, x: record.x, y: record.y,
                                        buttons: record.buttons, triggerArmed: record.triggerArmed))
        }
        // An absolute-mouse gun drives the OS cursor too, so the system
        // cursor duplicates the gun's position. Hide the System Mouse
        // crosshair while it overlaps a device cursor: one gun must not
        // render (or fire triggers) twice.
        if systemCursorActive, !snapshot.contains(where: { Self.overlaps($0.x, $0.y, systemCursor.x, systemCursor.y) }) {
            snapshot.append(CursorState(id: 0, name: "System Mouse", x: systemCursor.x, y: systemCursor.y,
                                        buttons: systemCursorButtons, triggerArmed: systemCursorArmed))
        }
        cursors = snapshot
    }

    /// Two normalized cursor positions close enough to be the same pointer.
    private static func overlaps(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Bool {
        abs(ax - bx) < 0.012 && abs(ay - by) < 0.012
    }

    /// Discards trigger presses accumulated while no consumer was polling
    /// (outside cabinet mode). Without this, the press that enters cabinet
    /// mode — or any earlier click or gun pull — is consumed by the first
    /// `pollTriggers` after entry and launches the game under the cursor.
    func clearArmedTriggers() {
        systemCursorArmed = false
        for record in devices.values {
            record.triggerArmed = false
            // Held buttons must not re-arm on the next rebuild.
            record.previousButtons = record.buttons
        }
        rebuildCursors()
    }

    /// Consumes any armed triggers, calling the handler for each.
    func pollTriggers() {
        for (i, var state) in cursors.enumerated() where state.triggerArmed {
            state.triggerArmed = false
            cursors[i] = state
            if state.id == 0 {
                systemCursorArmed = false
            } else {
                devices[state.id]?.triggerArmed = false
            }
            notifyTriggerObservers(state)
        }
    }

    // MARK: - IOKit helpers

    private static func registryID(of device: IOHIDDevice) -> UInt64 {
        // RegistryEntryID is the stable per-interface identity. Composite
        // devices can also expose a random RegistryEntryID, so a random
        // fallback would let the same interface register twice; the USB
        // location ID is stable across callbacks and interfaces.
        let prop = IOHIDDeviceGetProperty(device, "RegistryEntryID" as CFString)
        if let number = prop as? NSNumber { return number.uint64Value }
        if let location = locationID(of: device) { return location }
        return UInt64.random(in: 1...UInt64.max)
    }

    /// USB location of the physical device an HID interface belongs to.
    /// Identical for every interface of one composite device.
    private static func locationID(of device: IOHIDDevice) -> UInt64? {
        guard let number = IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber else {
            return nil
        }
        return number.uint64Value
    }

    private static func productName(of device: IOHIDDevice) -> String? {
        IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
    }

    /// Absolute vs relative heuristic: guns report large logical ranges
    /// (0...32767 and up); mice report small deltas.
    private static func isAbsolute(_ element: IOHIDElement) -> Bool {
        let min = Double(IOHIDElementGetLogicalMin(element))
        let max = Double(IOHIDElementGetLogicalMax(element))
        return (max - min) > 4096
    }
}
