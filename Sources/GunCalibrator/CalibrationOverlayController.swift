import AppKit
import IOKit.hid
import GunCalibrationLib

/// Presents the fullscreen calibration screen on the cabinet display and
/// runs one gun at a time through the four-bullseye crosshair setting
/// sequence from the Retro Shooter manual. Gun triggers arrive over raw
/// HID; each gun is identified by its PID (0x5750 = gun 1, 0x5751 = gun 2).
@MainActor
final class CalibrationOverlayController: NSWindowController, NSWindowDelegate, CalibrationOverlayDisplaying {
    private var windowPresented = false
    private var screenIndex = 0
    private let monitor = GunTriggerMonitor()

    /// Session per gun PID; survives the gun's post-calibration USB reboot.
    private var sessions: [Int32: CalibrationSession] = [:]
    private var completedPIDs: Set<Int32> = []
    private var activePID: Int32?
    /// Overlay state painted by the content view.
    private var state = CalibrationOverlayState()

    init() {
        let window = CalibrationWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .normal
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary, .canJoinAllSpaces]
        window.acceptsMouseMovedEvents = true
        super.init(window: window)
        window.delegate = self
        window.onEscape = { [weak self] in self?.hide() }
        window.contentView = CalibrationOverlayView()

        monitor.onTrigger = { [weak self] pid in
            self?.handleTrigger(pid: pid)
        }
        monitor.onGunSeen = { [weak self] pid, label in
            self?.noteGun(pid: pid, label: label)
        }
        monitor.start()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - CalibrationOverlayDisplaying

    func present(screenIndex: Int?) {
        guard let screenIndex, let window else {
            hide()
            return
        }
        self.screenIndex = screenIndex
        windowPresented = true
        // Reset for a fresh run; sessions keyed by PID survive across
        // presentations so a gun that finished is not asked again.
        activePID = nil
        updateState()
        window.setFrame(screenFrame(), display: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        if !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.hide()
    }

    private func hide() {
        guard windowPresented else { return }
        windowPresented = false
        NSCursor.unhide()
        window?.orderOut(nil)
    }

    /// Called when the full-screen Space finishes closing; order the window
    /// out so the overlay does not linger on the desktop Space.
    func windowDidExitFullScreen(_ notification: Notification) {
        if !windowPresented {
            window?.orderOut(nil)
        }
    }

    // MARK: - Gun flow

    private func noteGun(pid: Int32, label: String) {
        guard sessions[pid] == nil else { return }
        sessions[pid] = CalibrationSession()
        NSLog("Mamer calibrator: gun seen pid=%d label=%@", pid, label)
        updateState()
    }

    private func handleTrigger(pid: Int32) {
        guard windowPresented else { return }
        let label = monitor.label(forPID: pid)
        if let active = activePID {
            guard active == pid else {
                flashWrongGun(pid: pid, label: label)
                return
            }
            advance(pid: pid, label: label)
            return
        }
        guard !completedPIDs.contains(pid) else {
            NSLog("Mamer calibrator: %@ already calibrated, trigger ignored", label)
            return
        }
        if sessions[pid] == nil {
            sessions[pid] = CalibrationSession()
        }
        activePID = pid
        NSLog("Mamer calibrator: %@ starts calibration", label)
        advance(pid: pid, label: label)
    }

    /// Counts the shot and advances (or finishes) the gun's session.
    private func advance(pid: Int32, label: String) {
        guard var session = sessions[pid] else { return }
        let completed = session.recordShot()
        sessions[pid] = session
        NSLog("Mamer calibrator: %@ shot %d of %d", label, session.shotsRecorded, CalibrationSession.sequence.count)
        if completed {
            completedPIDs.insert(pid)
            activePID = nil
            NSLog("Mamer calibrator: %@ calibration complete", label)
        }
        updateState()
    }

    private func flashWrongGun(pid: Int32, label: String) {
        if let active = activePID {
            NSLog("Mamer calibrator: %@ fired while %@ is calibrating, ignored", label, monitor.label(forPID: active))
        }
        updateState(wrongGunLabel: label)
        // Clear the hint shortly after.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self?.updateState(wrongGunLabel: nil)
        }
    }

    private func updateState(wrongGunLabel: String? = nil) {
        guard let view = window?.contentView as? CalibrationOverlayView else { return }
        var state = CalibrationOverlayState()

        if let active = activePID {
            let session = sessions[active] ?? CalibrationSession()
            state.statusLines = ["\(monitor.label(forPID: active)) — bullseye \(session.shotsRecorded + 1) of \(CalibrationSession.sequence.count)"]
            if let target = session.currentTarget {
                state.bullseye = CalibrationSession.position(of: target)
            }
            state.statusLines.append("Aim at the bullseye and pull the trigger.")
        } else {
            let remaining = sessions.keys.filter { !completedPIDs.contains($0) }
            if remaining.isEmpty, !sessions.isEmpty {
                state.statusLines = ["Calibration complete — press Esc to return."]
            } else {
                state.bullseye = CalibrationSession.position(of: .center)
                state.statusLines = [
                    "Shoot the bullseye with the gun you want to calibrate.",
                    "Press the gun's START button first to enter crosshair setting mode.",
                ]
                for pid in sessions.keys.sorted(by: { monitor.label(forPID: $0) < monitor.label(forPID: $1) }) {
                    let label = monitor.label(forPID: pid)
                    if completedPIDs.contains(pid) {
                        state.statusLines.append("\(label): calibrated")
                    } else {
                        state.statusLines.append("\(label): waiting")
                    }
                }
            }
        }
        state.statusLines.append("Stand at your normal play distance (max 3.5 m). Avoid direct sunlight on the screen.")
        if let wrongGunLabel {
            state.hint = "\(wrongGunLabel) fired — wait for the other gun to finish."
        }
        self.state = state
        view.state = state
        NSCursor.hide()
    }

    private func screenFrame() -> NSRect {
        let screens = NSScreen.screens
        guard screens.indices.contains(screenIndex) else { return NSScreen.main?.frame ?? .zero }
        return screens[screenIndex].frame
    }

    deinit {
        // The IOHID callbacks hold an unretained context; tear them down on
        // the main actor before this instance goes away.
        MainActor.assumeIsolated { monitor.stop() }
    }
}

/// What the content view paints.
struct CalibrationOverlayState {
    /// Normalized bullseye position, top-left origin; nil hides it.
    var bullseye: (x: Double, y: Double)?
    var statusLines: [String] = []
    /// Transient warning shown after a wrong-gun trigger.
    var hint: String?
}

/// Fullscreen black canvas with the current bullseye and instructions.
@MainActor
final class CalibrationOverlayView: NSView {
    var state = CalibrationOverlayState() {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()

        if let bullseye = state.bullseye {
            drawBullseye(at: NSPoint(x: bullseye.x * bounds.width, y: bullseye.y * bounds.height))
        }

        var y = bounds.height - 60
        for line in state.statusLines {
            drawLine(line, at: y, size: 22, bold: false)
            y -= 32
        }
        if let hint = state.hint {
            drawLine(hint, at: 40, size: 26, bold: true, color: .systemRed)
        }
    }

    private func drawBullseye(at center: NSPoint) {
        let radii: [CGFloat] = [70, 52, 34, 16]
        for (index, radius) in radii.enumerated() {
            let color: NSColor = index % 2 == 0 ? .white : .black
            color.setFill()
            let circle = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            circle.fill()
        }
        // Crosshair ticks so the exact aim point reads at distance.
        NSColor.white.setStroke()
        let cross = NSBezierPath()
        for delta in [-CGFloat(84), CGFloat(84)] {
            cross.move(to: NSPoint(x: center.x + delta, y: center.y))
            cross.line(to: NSPoint(x: center.x + (delta > 0 ? 76 : -76), y: center.y))
            cross.move(to: NSPoint(x: center.x, y: center.y + delta))
            cross.line(to: NSPoint(x: center.x, y: center.y + (delta > 0 ? 76 : -76)))
        }
        cross.lineWidth = 3
        cross.stroke()
    }

    private func drawLine(_ text: String, at y: CGFloat, size: CGFloat, bold: Bool, color: NSColor = .white) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: bold ? NSFont.systemFont(ofSize: size, weight: .bold) : NSFont.systemFont(ofSize: size),
            .foregroundColor: color,
        ]
        let string = text as NSString
        let width = string.size(withAttributes: attrs).width
        string.draw(at: NSPoint(x: (bounds.width - width) / 2, y: y), withAttributes: attrs)
    }
}

/// Raw HID trigger monitor: reports primary-trigger presses per gun PID.
/// Runs its own IOHIDManager with device-level input callbacks (manager
/// callbacks never fire for directly-opened devices, and identical guns
/// share element cookies, so routing is per device).
@MainActor
final class GunTriggerMonitor {
    private final class Record {
        let device: IOHIDDevice
        let pid: Int32
        let name: String
        var buttons: UInt32 = 0
        var callbackBox: CallbackBox?

        init(device: IOHIDDevice, pid: Int32, name: String) {
            self.device = device
            self.pid = pid
            self.name = name
        }
    }

    private final class CallbackBox {
        weak var monitor: GunTriggerMonitor?
        let device: IOHIDDevice

        init(monitor: GunTriggerMonitor, device: IOHIDDevice) {
            self.monitor = monitor
            self.device = device
        }
    }

    private var manager: IOHIDManager?
    private var records: [Record] = []
    private var labels: [Int32: String] = [:]

    var onTrigger: ((Int32) -> Void)?
    /// Fired when a gun first attaches, so the overlay can prompt for it.
    var onGunSeen: ((Int32, String) -> Void)?

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDDeviceUsagePageKey: 0x01] as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let monitor = Unmanaged<GunTriggerMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in monitor.addDevice(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let monitor = Unmanaged<GunTriggerMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in monitor.removeDevice(device) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = mgr
    }

    func stop() {
        guard let manager else { return }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        for record in records {
            IOHIDDeviceRegisterInputValueCallback(record.device, nil, nil)
            record.callbackBox = nil
            IOHIDDeviceClose(record.device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        records.removeAll()
        self.manager = nil
    }

    private func addDevice(_ device: IOHIDDevice) {
        guard manager != nil else { return }
        let name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? ""
        guard name.contains("Retro Shooter") else { return }
        let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.int32Value ?? 0
        guard !records.contains(where: { $0.device === device }) else { return }
        let record = Record(device: device, pid: pid, name: name)
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            NSLog("Mamer calibrator: open failed for %@", name)
            return
        }
        records.append(record)
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let box = CallbackBox(monitor: self, device: device)
        record.callbackBox = box
        IOHIDDeviceRegisterInputValueCallback(device, { ctx, _, _, value in
            guard let ctx else { return }
            let box = Unmanaged<CallbackBox>.fromOpaque(ctx).takeUnretainedValue()
            guard let monitor = box.monitor else { return }
            let element = IOHIDValueGetElement(value)
            let usagePage = IOHIDElementGetUsagePage(element)
            let usage = IOHIDElementGetUsage(element)
            let intValue = IOHIDValueGetIntegerValue(value)
            Task { @MainActor in
                monitor.handleValue(device: box.device, usagePage: usagePage, usage: usage, intValue: intValue)
            }
        }, Unmanaged.passUnretained(box).toOpaque())

        let label = Self.label(forName: name, pid: pid)
        labels[pid] = label
        NSLog("Mamer calibrator: gun attached %@ (pid=%d)", name, pid)
        onGunSeen?(pid, label)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        guard let index = records.firstIndex(where: { $0.device === device }) else { return }
        let record = records.remove(at: index)
        IOHIDDeviceRegisterInputValueCallback(record.device, nil, nil)
        record.callbackBox = nil
        IOHIDDeviceClose(record.device, IOOptionBits(kIOHIDOptionsTypeNone))
        NSLog("Mamer calibrator: gun removed %@", record.name)
    }

    private func handleValue(device: IOHIDDevice, usagePage: UInt32, usage: UInt32, intValue: Int) {
        guard let record = records.first(where: { $0.device === device }) else { return }
        guard usagePage == 0x09, usage == 1 else { return }
        let bit: UInt32 = 1
        if intValue != 0 {
            if record.buttons & bit == 0 {
                onTrigger?(record.pid)
            }
            record.buttons |= bit
        } else {
            record.buttons &= ~bit
        }
    }

    func label(forPID pid: Int32) -> String {
        labels[pid] ?? "Gun \(pid)"
    }

    private static func label(forName name: String, pid: Int32) -> String {
        // "3A-3H Retro Shooter 1" -> "Gun 1"; fall back to the PID.
        if let suffix = name.split(separator: " ").last, suffix.allSatisfy(\.isNumber) {
            return "Gun \(suffix)"
        }
        return "Gun \(pid)"
    }
}

/// Borderless windows refuse key status by default; the calibration
/// overlay needs it for Escape.
@MainActor
final class CalibrationWindow: NSWindow {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
