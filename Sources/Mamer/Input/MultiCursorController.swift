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
    /// Player number read from the gun's own switch (1 or 2); nil until
    /// classified.
    var player: Int?

    init(id: UInt64, name: String, x: Double = 0.5, y: Double = 0.5, buttons: UInt32 = 0, triggerArmed: Bool = false, player: Int? = nil) {
        self.id = id
        self.name = name
        self.x = x
        self.y = y
        self.buttons = buttons
        self.triggerArmed = triggerArmed
        self.player = player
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
        /// USB product ID; the RetroShooter player switch keeps the PID
        /// stable per gun, so it keys the persisted player classification.
        let pid: Int32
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
        /// Context box handed to the device's input callback; kept alive by
        /// the record so the callback can always resolve controller and
        /// device.
        var inputBox: DeviceInputBox?
        /// Player number from the gun's switch (1/2), nil until observed or
        /// restored from the store.
        var player: Int?
        /// Logs the first input event this device delivers, so a gun that
        /// registers but never streams is visible in the console.
        var didLogInput = false

        init(device: IOHIDDevice, id: UInt64, name: String, pid: Int32) {
            self.device = device
            self.id = id
            self.name = name
            self.pid = pid
        }
    }

    /// The device-level input callback is a C function pointer, so it
    /// cannot capture context; everything it needs travels in this box
    /// passed as the callback context. The controller is weak because the
    /// box outlives the callback registration window.
    private final class DeviceInputBox {
        weak var controller: MultiCursorController?
        let device: IOHIDDevice

        init(controller: MultiCursorController, device: IOHIDDevice) {
            self.controller = controller
            self.device = device
        }
    }

    private var manager: IOHIDManager?
    private var devices: [UInt64: DeviceRecord] = [:]
    /// HIDDriverKit never delivers axis element values of the virtual
    /// mice through the runloop input callback (buttons arrive, axes do
    /// not), so axes are read by polling `IOHIDDeviceGetValue`. The
    /// callback keeps handling buttons and the guns' keyboard usages.
    private var axisPollTimer: Timer?
    private var systemCursorActive = false
    private var localMouseMonitor: Any?
    /// Warp the system cursor to a safe spot whenever a gun reports
    /// movement, so gun aim never drags the macOS pointer.
    private let pinSystemCursor: Bool
    /// True in virtual-HID daemon mode: the daemon seizes the real guns,
    /// so they must not be opened here; the virtual devices (PIDs
    /// 0x6001/0x6002) provide the crosshairs instead.
    private let ignoreRealGunPIDs: Bool
    /// Last point the cursor was warped to, so repeated gun reports in one
    /// stream warp once instead of fighting the trackpad every sample.
    private var lastPinPoint: CGPoint?
    /// Persisted player classification per gun PID.
    private let playerStore: GunPlayerStore?
    private var playerByPID: [Int32: Int] = [:]

    init(playerStore: GunPlayerStore? = nil, pinSystemCursor: Bool = true, ignoreRealGunPIDs: Bool = false) {
        self.playerStore = playerStore
        self.playerByPID = playerStore?.load() ?? [:]
        self.pinSystemCursor = pinSystemCursor
        self.ignoreRealGunPIDs = ignoreRealGunPIDs
    }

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
        // HID device access is gated by the Input Monitoring privacy
        // setting (kTCCServiceListenEvent). Without approval the manager
        // silently matches nothing and the guns never appear; requesting
        // here makes macOS show the prompt on first run instead of
        // failing silently.
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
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

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if openResult != kIOReturnSuccess {
            // Typically the Input Monitoring permission was denied or the
            // prompt was dismissed: no matching callbacks will ever fire.
            NSLog("Mamer cursor manager open failed (%#x) — Input Monitoring may be denied", openResult)
        }
        manager = mgr

        // 125 Hz device rate: 8 ms reads a fresh value most ticks without
        // burning the runloop.
        axisPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 125.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollAxes() }
        }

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
                // Absolute-mouse guns reveal the OS cursor on every report,
                // undoing the cabinet's NSCursor.hide(); re-assert while the
                // cabinet window is active.
                if self.systemCursorWindow != nil {
                    NSCursor.hide()
                }
                switch event.type {
                case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                    self.updateSystemPosition()
                case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                    self.updateSystemPosition()
                    // With device cursors attached, macOS synthesizes every
                    // gun pull as an OS click at the merged pointer
                    // position; arming the System Mouse would fire a
                    // duplicate (or, with two guns, a phantom shot at the
                    // last-moved gun's aim point). Genuine mouse clicks only
                    // arm when no device cursor exists.
                    if self.devices.isEmpty {
                        self.systemCursorButtons |= 1 << UInt32(event.buttonNumber)
                        self.systemCursorArmed = true
                    }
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
        axisPollTimer?.invalidate()
        axisPollTimer = nil
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let manager {
            // Drop the unretained context before closing so a callback can
            // never fire against a deallocated controller.
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        // Devices were opened directly, so the manager does not close them.
        for record in devices.values {
            closeDevice(record)
        }
        manager = nil
        devices.removeAll()
        systemCursorActive = false
        systemCursorArmed = false
        systemCursorButtons = 0
        systemCursor = (0.5, 0.5)
        cursors = []
        lastPinPoint = nil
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
        // Gamepads (PrimaryUsage 5) expose absolute joystick axes; they are
        // gamepad sources, not pointers, and must never grow a crosshair.
        // HIDGamepadSource seizes them, so a cursor record here would sit
        // dead while the pad still navigates.
        guard Self.primaryUsage(of: device) != 5 else { return }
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

        let pid = Self.productID(of: device)
        // Virtual-HID mode: the gun-daemon seizes the real guns, so they
        // must not be opened here; the virtual devices feed the
        // crosshairs instead. Virtual joysticks are always skipped so a
        // gun never grows two crosshairs (the LocationID dedupe below is
        // a second guard).
        if ignoreRealGunPIDs, Self.isRealGunPID(pid) {
            NSLog("Mamer cursor skip (daemon-seized gun): %@", Self.productName(of: device) ?? "gun")
            return
        }
        if Self.isVirtualGunStickPID(pid) {
            return
        }
        // The daemon writes player assignments into the shared store;
        // re-read when a virtual device attaches so its player is fresh.
        if Self.isVirtualGunMousePID(pid), playerStore != nil {
            playerByPID = playerStore?.load() ?? playerByPID
        }

        let record = DeviceRecord(
            device: device,
            id: id,
            name: Self.productName(of: device) ?? "Pointer \(devices.count + 1)",
            pid: pid
        )
        record.player = playerByPID[record.pid]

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

        // Input callbacks must be registered on the device itself: the
        // device is opened directly, so manager-level input callbacks never
        // fire for it. The box carries controller and device into the C
        // callback, which cannot capture context, and two identical guns
        // share every element cookie value, so routing starts from the box's
        // device rather than a cookie lookup.
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let box = DeviceInputBox(controller: self, device: device)
        record.inputBox = box
        IOHIDDeviceRegisterInputValueCallback(device, { ctx, _, _, value in
            guard let ctx else { return }
            let box = Unmanaged<DeviceInputBox>.fromOpaque(ctx).takeUnretainedValue()
            guard let controller = box.controller else { return }
            // IOHIDValue is only valid for the duration of the callback, so
            // copy the fields before hopping to the main actor.
            let element = IOHIDValueGetElement(value)
            let cookie = IOHIDElementGetCookie(element)
            let usagePage = IOHIDElementGetUsagePage(element)
            let usage = IOHIDElementGetUsage(element)
            let intValue = IOHIDValueGetIntegerValue(value)
            Task { @MainActor in
                controller.handleValue(device: box.device, cookie: cookie, usagePage: usagePage, usage: usage, intValue: intValue)
            }
        }, Unmanaged.passUnretained(box).toOpaque())

        rebuildCursors()
        NSLog("Cursor device attached: %@", record.name)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        // Use the ID captured at attach time; re-deriving it could produce a
        // different random fallback and leave the record behind forever.
        guard let id = devices.first(where: { $0.value.device === device })?.key,
              let record = devices.removeValue(forKey: id) else { return }
        closeDevice(record)
        rebuildCursors()
        NSLog("Cursor device removed: %@", record.name)
    }

    private func closeDevice(_ record: DeviceRecord) {
        IOHIDDeviceRegisterInputValueCallback(record.device, nil, nil)
        record.inputBox = nil
        IOHIDDeviceUnscheduleFromRunLoop(record.device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(record.device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    // MARK: - Player switch classification

    /// Reads the gun's player switch from its keyboard data and persists
    /// the result per PID. Arrow keys (0x4F...0x52) mark the player 2 gun;
    /// the player 1 gun sends letters instead. Once one gun is classified,
    /// the other gun's any keyboard usage identifies it as the remaining
    /// player by elimination.
    private func classifyPlayer(record: DeviceRecord, keyboardUsage: UInt32) {
        guard record.player == nil else { return }
        let isArrow = (0x4F...0x52).contains(keyboardUsage)
        let player: Int?
        if isArrow {
            player = 2
        } else if devices.values.contains(where: { $0 !== record && $0.player == 2 }) {
            player = 1
        } else {
            player = nil
        }
        guard let player else { return }
        record.player = player
        playerByPID[record.pid] = player
        playerStore?.save(playerByPID)
        NSLog("Mamer gun switch: %@ -> P%d (usage=0x%02x)", record.name, player, keyboardUsage)
        rebuildCursors()
    }

    // MARK: - Input handling

    /// Polls axis values directly. See `axisPollTimer`: the input callback
    /// never fires for the virtual mice's X/Y elements, while
    /// `IOHIDDeviceGetValue` returns the live state (MAME's probe reads
    /// the same devices the same way).
    private func pollAxes() {
        guard !devices.isEmpty else { return }
        var changed = false
        for record in devices.values {
            if let element = record.xElement {
                let pointer = UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity: 1)
                defer { pointer.deallocate() }
                if IOHIDDeviceGetValue(record.device, element, pointer) == kIOReturnSuccess {
                    let before = record.x
                    applyAxis(value: IOHIDValueGetIntegerValue(pointer.pointee.takeUnretainedValue()), element: element,
                              absolute: record.xAbsolute, to: &record.x, invert: false)
                    if record.x != before {
                        changed = true
                        logFirstInput(record)
                    }
                }
            }
            if let element = record.yElement {
                let pointer = UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity: 1)
                defer { pointer.deallocate() }
                if IOHIDDeviceGetValue(record.device, element, pointer) == kIOReturnSuccess {
                    let before = record.y
                    applyAxis(value: IOHIDValueGetIntegerValue(pointer.pointee.takeUnretainedValue()), element: element,
                              absolute: record.yAbsolute, to: &record.y, invert: true)
                    if record.y != before {
                        changed = true
                        logFirstInput(record)
                    }
                }
            }
        }
        if changed {
            pinCursorIfNeeded()
            rebuildCursors()
            notifyChangeObservers()
        }
    }

    private func logFirstInput(_ record: DeviceRecord) {
        guard !record.didLogInput else { return }
        record.didLogInput = true
        NSLog("Mamer cursor input: %@ x=%.4f y=%.4f", record.name, record.x, record.y)
    }

    private func handleValue(device: IOHIDDevice, cookie: UInt32, usagePage: UInt32, usage: UInt32, intValue: Int) {
        // Two identical guns share every element cookie value, so routing
        // must start from the source device the manager callback names; the
        // cookie only confirms the element belongs to this record's
        // registered set (its mouse axes, not a second collection's).
        guard let record = devices.values.first(where: { $0.device === device }),
              record.elementCookies.contains(cookie) else {
            // Keyboard usages lie outside the registered set and carry the
            // gun's player switch: the player 2 gun sends arrow keys for
            // its d-pad, the player 1 gun sends letters.
            if usagePage == 0x07, intValue != 0,
               let record = devices.values.first(where: { $0.device === device }) {
                classifyPlayer(record: record, keyboardUsage: usage)
            }
            return
        }

        if usagePage == 0x01, usage == 0x30, let element = record.xElement {
            applyAxis(value: intValue, element: element, absolute: record.xAbsolute, to: &record.x, invert: false)
            pinCursorIfNeeded()
            logFirstInput(record)
        } else if usagePage == 0x01, usage == 0x31, let element = record.yElement {
            applyAxis(value: intValue, element: element, absolute: record.yAbsolute, to: &record.y, invert: true)
            pinCursorIfNeeded()
            logFirstInput(record)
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

    /// Guns are absolute mice, so macOS moves the system cursor on every
    /// report. Warp it back to a fixed, out-of-the-way point on the
    /// primary screen's right edge (clear of hot corners, menu bar and
    /// dock). Skipped when the cursor already sits at the pin point, so a
    /// stream of gun reports warps once and a trackpad can retake the
    /// cursor between movements.
    private func pinCursorIfNeeded() {
        guard pinSystemCursor, let screen = NSScreen.main else { return }
        let frame = screen.frame
        // Quartz global coordinates: origin at the primary screen's top-left.
        let point = CGPoint(x: frame.maxX - 16, y: frame.height / 2)
        guard point != lastPinPoint else { return }
        CGWarpMouseCursorPosition(point)
        lastPinPoint = point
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
            // Only the primary button (usage 1) is a trigger. Secondary
            // buttons belong to gamepad handling (right button = filter
            // mode toggle) and must not double as gun triggers.
            if pressed & 1 != 0 {
                record.triggerArmed = true
                record.previousButtons = record.buttons
            }
            snapshot.append(CursorState(id: record.id, name: record.name, x: record.x, y: record.y,
                                        buttons: record.buttons, triggerArmed: record.triggerArmed,
                                        player: record.player))
        }
        // An absolute-mouse gun drives the OS cursor too, so with device
        // cursors present the System Mouse is only a duplicate — often
        // offset from the gun's own position because macOS maps the
        // merged pointer slightly differently. Hide it entirely: real
        // mouse users still see it when no device cursors exist.
        if systemCursorActive, snapshot.isEmpty {
            snapshot.append(CursorState(id: 0, name: "System Mouse", x: systemCursor.x, y: systemCursor.y,
                                        buttons: systemCursorButtons, triggerArmed: systemCursorArmed))
        }
        cursors = snapshot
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

    private static func productID(of device: IOHIDDevice) -> Int32 {
        (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.int32Value ?? 0
    }

    /// RetroShooter gun PIDs, seized by the gun daemon in virtual-HID mode.
    static func isRealGunPID(_ pid: Int32) -> Bool {
        pid == 0x5750 || pid == 0x5751
    }

    /// Virtual absolute mice published by the MamerGunHID dext, one per
    /// gun slot.
    static func isVirtualGunMousePID(_ pid: Int32) -> Bool {
        pid == 0x6001 || pid == 0x6002
    }

    /// Virtual joysticks published by the MamerGunHID dext; the mouse of
    /// the same gun already carries the crosshair.
    static func isVirtualGunStickPID(_ pid: Int32) -> Bool {
        pid == 0x6011 || pid == 0x6012
    }

    /// Absolute vs relative: relative devices (mice, trackpads) report
    /// deltas and their logical minimum is negative (-127...127); absolute
    /// devices (light guns, touchscreens) report positions with a
    /// non-negative minimum. RetroShooter-style guns use small absolute
    /// ranges (0...1023), so a pure range check misclassifies them — the
    /// minimum sign is the reliable discriminator.
    private static func isAbsolute(_ element: IOHIDElement) -> Bool {
        let min = Double(IOHIDElementGetLogicalMin(element))
        let max = Double(IOHIDElementGetLogicalMax(element))
        guard max > min, min >= 0 else { return false }
        return (max - min) > 512
    }

    private static func primaryUsage(of device: IOHIDDevice) -> Int {
        (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
    }
}
