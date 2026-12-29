import AppKit
import IOKit.hid
import GunCalibrationLib
import OnGunCalibrationLib

/// Presents the fullscreen on-gun calibration screen on the cabinet
/// display and runs one gun at a time through its family's target
/// sequence. Gun triggers arrive over raw HID; every physical light gun
/// `GunModel` knows is monitored, keyed by PID.
///
/// The protocol each gun speaks comes from `OnGunCalibrationRegistry`:
/// the gun samples its own camera when the host reports a shot and stores
/// its mapping on save. Only families with a backend can be calibrated
/// here (today: RetroShooter); other guns are reported as unsupported.
/// Esc, quitting or the backend's timeout abort the run, which leaves the
/// gun's stored calibration untouched.
@MainActor
final class CalibrationOverlayController: NSWindowController, NSWindowDelegate, CalibrationOverlayDisplaying {
    /// The gun being calibrated.
    private struct ActiveRun {
        let pid: Int32
        let label: String
        let session: OnGunCalibrationSession
    }

    private var windowPresented = false
    private var screenIndex = 0
    private let monitor = GunTriggerMonitor()
    private let registry: OnGunCalibrationRegistry

    private var seenPIDs: Set<Int32> = []
    /// Guns whose turn was skipped with the side button in this showing.
    private var skippedPIDs: Set<Int32> = []
    /// Guns whose calibration was saved in this showing.
    private var round = OnGunCalibrationRound()
    private var active: ActiveRun?
    private var timeout: Task<Void, Never>?
    /// True while the backend's "saving" screen is up; triggers are ignored.
    private var saving = false
    private let app: NSApplication
    private var failure: String?
    /// Each gun's raw aim, drawn while no gun is calibrating so the result
    /// can be checked: after a good calibration the crosshair sits under
    /// the barrel everywhere on the screen.
    private var crosshairs: [Int32: (x: Double, y: Double)] = [:]
    /// Called after the overlay hides (Esc); the standalone CLI exits here.
    var onDismiss: (() -> Void)?
    /// True once any gun saved a calibration in the current showing; a
    /// gun whose save failed does not count.
    var savedAny: Bool { round.savedAny }

    init(registry: OnGunCalibrationRegistry, app: NSApplication) {
        self.app = app
        self.registry = registry
        let window = CalibrationWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        // A borderless window over the whole screen at screen-saver level,
        // not native full screen: a full-screen Space outlives orderOut and
        // a helper that macOS declines to activate stays behind OmniEmu.
        window.level = .screenSaver
        window.backgroundColor = .black
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.acceptsMouseMovedEvents = true
        super.init(window: window)
        window.delegate = self
        window.onEscape = { [weak self] in self?.hide() }
        window.contentView = CalibrationOverlayView()

        monitor.onTrigger = { [weak self] pid in
            self?.handleTrigger(pid: pid)
        }
        // The gun's side button: cancel a run, skip a turn, or close.
        monitor.onCancel = { [weak self] pid in
            self?.handleSideButton(pid: pid)
        }
        monitor.onAim = { [weak self] pid, x, y in
            self?.updateCrosshair(pid: pid, x: x, y: y)
        }
        monitor.onGunSeen = { [weak self] pid, label in
            self?.noteGun(pid: pid, label: label)
        }
        monitor.start()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Stops the HID monitor. The service calls this before releasing the
    /// overlay, because the monitor's callbacks hold an unretained context.
    func stop() {
        abortActive(reason: "calibrator stopping")
        monitor.stop()
        hide()
    }

    // MARK: - CalibrationOverlayDisplaying

    func present(screenIndex: Int?) {
        guard let screenIndex, let window else {
            hide()
            return
        }
        self.screenIndex = screenIndex
        windowPresented = true
        failure = nil
        // Every showing is a fresh round: the helper process outlives the
        // window, so guns finished last time must be offered again.
        skippedPIDs = []
        round = OnGunCalibrationRound()
        updateState()
        window.setFrame(screenFrame(), display: true)
        app.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        // OmniEmu yields activation just after launching the helper; ask
        // again once that yield has landed so the window gets Esc.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.windowPresented else { return }
            self.app.activate()
            self.window?.makeKeyAndOrderFront(nil)
        }
        NSCursor.hide()
    }

    private func hide() {
        guard windowPresented else { return }
        abortActive(reason: "escape")
        windowPresented = false
        NSCursor.unhide()
        window?.orderOut(nil)
        onDismiss?()
    }

    // MARK: - Gun flow

    private func noteGun(pid: Int32, label: String) {
        guard seenPIDs.insert(pid).inserted else { return }
        NSLog("OmniEmu calibrator: gun seen pid=%d label=%@", pid, label)
        updateState()
    }

    private func handleTrigger(pid: Int32) {
        guard windowPresented, !saving else { return }
        let label = monitor.label(forPID: pid)
        if let active {
            guard active.pid == pid else {
                flashWrongGun(label: label)
                return
            }
            recordShot(active)
            return
        }
        guard !round.isCompleted(pid) else {
            NSLog("OmniEmu calibrator: %@ already calibrated, trigger ignored", label)
            return
        }
        if let expected = nextPID(), expected != pid {
            flashWrongGun(label: label)
            return
        }
        start(pid: pid, label: label)
    }

    /// Side button, so the cabinet needs no keyboard: during a run it
    /// cancels that run (nothing saved); on a gun's turn it skips that gun;
    /// otherwise it closes the screen.
    private func handleSideButton(pid: Int32) {
        guard windowPresented, !saving else { return }
        if let active {
            guard active.pid == pid else { return }
            abortActive(reason: "side button")
            failure = String(localized: "\(theme(for: pid).title): cancelled — nothing was saved.")
            updateState()
        } else if nextPID() == pid {
            skippedPIDs.insert(pid)
            NSLog("OmniEmu calibrator: %@ skipped", monitor.label(forPID: pid))
            updateState()
        } else {
            hide()
        }
    }

    /// First trigger pull on the centre bullseye: enter calibration on the
    /// gun and count that pull as the first shot.
    private func start(pid: Int32, label: String) {
        let vendorID = monitor.vendorID(forPID: pid)
        guard let backend = registry.backend(vendorID: vendorID, productID: Int(pid)) else {
            failure = String(localized: "\(label): no on-gun calibration for this gun model.")
            NSLog("OmniEmu calibrator: %@ (%04x:%04x) has no on-gun calibration backend", label, vendorID, pid)
            updateState()
            return
        }
        let session: OnGunCalibrationSession
        do {
            session = try backend.makeSession(vendorID: vendorID, productID: Int(pid))
            try session.begin()
        } catch {
            NSLog("OmniEmu calibrator: %@ cannot enter %@ calibration: %@", label, backend.name, "\(error)")
            failure = String(localized: "\(label): cannot talk to the gun (\(String(describing: error))).")
            updateState()
            return
        }
        failure = nil
        let run = ActiveRun(pid: pid, label: label, session: session)
        active = run
        armTimeout(run)
        NSLog("OmniEmu calibrator: %@ starts %@ calibration", label, backend.name)
        recordShot(run)
    }

    private func recordShot(_ run: ActiveRun) {
        do {
            try run.session.recordShot()
        } catch {
            NSLog("OmniEmu calibrator: %@ shot not delivered: %@", run.label, "\(error)")
            abortActive(reason: "send failed")
            failure = String(localized: "\(run.label): the gun stopped answering (\(String(describing: error))). Nothing was saved.")
            updateState()
            return
        }
        NSLog("OmniEmu calibrator: %@ shot %d of %d", run.label, run.session.shotsRecorded, run.session.targets.count)
        if run.session.isComplete {
            finish(run)
        }
        updateState()
    }

    /// Saves after the backend's pause, then keeps the saving screen up.
    private func finish(_ run: ActiveRun) {
        saving = true
        timeout?.cancel()
        let timing = run.session.timing
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timing.saveDelay * 1_000_000_000))
            guard let self else { return }
            let saved: Bool
            do {
                try run.session.save()
                saved = true
                NSLog("OmniEmu calibrator: %@ calibration saved on the gun", run.label)
            } catch {
                saved = false
                NSLog("OmniEmu calibrator: %@ save failed: %@", run.label, "\(error)")
                self.failure = String(localized: "\(run.label): saving failed (\(String(describing: error))). Nothing was saved — shoot the bullseye to try again.")
            }
            try? await Task.sleep(nanoseconds: UInt64(timing.savingDisplay * 1_000_000_000))
            self.saving = false
            // Only a successful save counts: a failed gun stays uncalibrated
            // (its turn comes up again) and never reports a saved round.
            self.round.runEnded(pid: run.pid, saved: saved)
            self.active = nil
            self.updateState()
        }
    }

    private func armTimeout(_ run: ActiveRun) {
        timeout?.cancel()
        let seconds = run.session.timing.sessionTimeout
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, self.active?.pid == run.pid, !self.saving else { return }
            self.abortActive(reason: "timeout")
            self.failure = String(localized: "\(run.label): timed out — nothing was saved. Shoot the bullseye to start again.")
            self.updateState()
        }
    }

    /// Discards the active gun's unsaved run; the gun keeps its stored
    /// calibration.
    private func abortActive(reason: String) {
        guard let run = active, !saving else { return }
        run.session.abort()
        timeout?.cancel()
        active = nil
        NSLog("OmniEmu calibrator: %@ calibration aborted (%@)", run.label, reason)
        updateState()
    }

    private func theme(for pid: Int32) -> PlayerTheme {
        PlayerTheme.forGun(pid: pid, fallbackTitle: monitor.label(forPID: pid))
    }

    private func isSupported(_ pid: Int32) -> Bool {
        registry.backend(vendorID: monitor.vendorID(forPID: pid), productID: Int(pid)) != nil
    }

    /// Whose turn it is: supported guns not yet calibrated, player 1 first.
    private func nextPID() -> Int32? {
        seenPIDs.subtracting(round.completedPIDs).subtracting(skippedPIDs)
            .filter(isSupported)
            .min { (theme(for: $0).player ?? 99, $0) < (theme(for: $1).player ?? 99, $1) }
    }

    private func updateCrosshair(pid: Int32, x: Double, y: Double) {
        crosshairs[pid] = (x, y)
        guard windowPresented, active == nil, let view = window?.contentView as? CalibrationOverlayView else { return }
        view.crosshairs = crosshairList()
    }

    private func crosshairList() -> [CalibrationCrosshair] {
        crosshairs.keys.sorted().map { pid in
            CalibrationCrosshair(label: theme(for: pid).title, color: theme(for: pid).color,
                                 x: crosshairs[pid]!.x, y: crosshairs[pid]!.y)
        }
    }

    private func flashWrongGun(label: String) {
        NSLog("OmniEmu calibrator: %@ fired out of turn, ignored", label)
        updateState(outOfTurnLabel: label)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self?.updateState()
        }
    }

    private func updateState(outOfTurnLabel: String? = nil) {
        guard let view = window?.contentView as? CalibrationOverlayView else { return }
        var state = CalibrationOverlayState()

        if let active, saving {
            let theme = theme(for: active.pid)
            state.theme = theme
            state.banner = theme.title
            state.lines = [CalibrationLine(String(localized: "Saving calibration on the gun…"), color: theme.color, large: true)]
        } else if let active, let target = active.session.currentTarget {
            let theme = theme(for: active.pid)
            let session = active.session
            state.theme = theme
            state.banner = theme.title
            state.bullseye = (target.x, target.y)
            state.lines = [
                CalibrationLine(String(localized: "Bullseye \(session.shotsRecorded + 1) of \(session.targets.count): \(target.name)"), color: theme.color, large: true),
                CalibrationLine(String(localized: "Aim at the bullseye, pull the trigger and hold still for a moment.")),
            ]
        } else if let next = nextPID() {
            let theme = theme(for: next)
            let target = registry.backend(vendorID: monitor.vendorID(forPID: next), productID: Int(next))?.targets.first
                ?? OnGunCalibrationTarget(name: String(localized: "centre"), x: 0.5, y: 0.5)
            state.theme = theme
            state.banner = theme.title
            state.bullseye = (target.x, target.y)
            state.lines = [
                CalibrationLine(String(localized: "\(theme.title): shoot the bullseye to start"), color: theme.color, large: true),
                CalibrationLine(String(localized: "\(theme.title): side button skips your turn"), color: theme.color),
                CalibrationLine(String(localized: "Saving replaces the calibration stored on the gun.")),
                CalibrationLine(String(localized: "The crosshairs show where each gun aims now; after a good calibration they sit under the barrel.")),
            ]
        } else if !seenPIDs.isEmpty {
            state.banner = String(localized: "ALL DONE")
            state.lines = [
                CalibrationLine(String(localized: "Done. Check the crosshairs, then press Esc or a side button."), large: true),
            ]
        } else {
            state.lines = [CalibrationLine(String(localized: "Waiting for a gun…"), large: true)]
        }
        // Per-gun status, coloured by player.
        for pid in seenPIDs.sorted(by: { (theme(for: $0).player ?? 99, $0) < (theme(for: $1).player ?? 99, $1) }) {
            let theme = theme(for: pid)
            let status = round.isCompleted(pid) ? String(localized: "calibrated")
                : skippedPIDs.contains(pid) ? String(localized: "skipped")
                : active?.pid == pid ? String(localized: "calibrating")
                : isSupported(pid) ? String(localized: "waiting") : String(localized: "not supported (other gun models need their own calibration)")
            state.lines.append(CalibrationLine("\(theme.title): \(status)", color: theme.color))
        }
        state.lines.append(CalibrationLine(String(localized: "Stand at your normal play distance (max 3.5 m). Esc closes without saving.")))
        if let failure {
            state.lines.append(CalibrationLine(failure, color: .systemOrange))
        }
        if let outOfTurnLabel, let turn = active?.pid ?? nextPID() {
            let current = theme(for: turn)
            state.hint = CalibrationLine(String(localized: "\(outOfTurnLabel.uppercased()): wait — it is \(current.title)'s turn"), color: current.color, large: true)
        }
        view.state = state
        view.crosshairs = active == nil ? crosshairList() : []
        NSCursor.hide()
    }

    private func screenFrame() -> NSRect {
        let screens = NSScreen.screens
        guard screens.indices.contains(screenIndex) else { return NSScreen.main?.frame ?? .zero }
        return screens[screenIndex].frame
    }
}

/// One line of text on the calibration screen.
struct CalibrationLine {
    let text: String
    let color: NSColor
    let large: Bool

    init(_ text: String, color: NSColor = .white, large: Bool = false) {
        self.text = text
        self.color = color
        self.large = large
    }
}

/// What the content view paints.
struct CalibrationOverlayState {
    /// Whose turn it is: colours the border, banner and bullseye.
    var theme: PlayerTheme?
    /// Huge title, e.g. "PLAYER 1".
    var banner: String?
    /// Normalized bullseye position, top-left origin; nil hides it.
    var bullseye: (x: Double, y: Double)?
    var lines: [CalibrationLine] = []
    /// Transient warning, e.g. a gun firing out of turn.
    var hint: CalibrationLine?
}

/// A gun's live aim, normalized, top-left origin.
struct CalibrationCrosshair {
    let label: String
    let color: NSColor
    let x: Double
    let y: Double
}

/// Fullscreen black canvas: player-coloured border and banner, the current
/// bullseye, live crosshairs and instructions.
@MainActor
final class CalibrationOverlayView: NSView {
    var state = CalibrationOverlayState() {
        didSet { needsDisplay = true }
    }
    var crosshairs: [CalibrationCrosshair] = [] {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()

        let accent = state.theme?.color ?? .white
        if state.theme != nil {
            accent.setStroke()
            let border = NSBezierPath(rect: bounds.insetBy(dx: 10, dy: 10))
            border.lineWidth = 20
            border.stroke()
        }
        if let banner = state.banner {
            drawLine(banner, at: bounds.height - 150, size: 96, bold: true, color: accent)
        }
        if let bullseye = state.bullseye {
            drawBullseye(at: point(x: bullseye.x, y: bullseye.y), color: accent)
        }
        for crosshair in crosshairs {
            drawCrosshair(crosshair)
        }

        var y = bounds.height * 0.62
        for line in state.lines {
            drawLine(line.text, at: y, size: line.large ? 34 : 22, bold: line.large, color: line.color)
            y -= line.large ? 50 : 32
        }
        if let hint = state.hint {
            drawLine(hint.text, at: 60, size: 40, bold: true, color: hint.color)
        }
    }

    /// Positions are top-left origin; AppKit views are bottom-left.
    private func point(x: Double, y: Double) -> NSPoint {
        NSPoint(x: x * bounds.width, y: (1 - y) * bounds.height)
    }

    private func drawCrosshair(_ crosshair: CalibrationCrosshair) {
        let center = point(x: crosshair.x, y: crosshair.y)
        crosshair.color.setStroke()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x - 30, y: center.y))
        path.line(to: NSPoint(x: center.x + 30, y: center.y))
        path.move(to: NSPoint(x: center.x, y: center.y - 30))
        path.line(to: NSPoint(x: center.x, y: center.y + 30))
        path.lineWidth = 4
        path.stroke()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: crosshair.color]
        crosshair.label.draw(at: NSPoint(x: center.x + 34, y: center.y + 6), withAttributes: attributes)
    }

    private func drawBullseye(at center: NSPoint, color accent: NSColor) {
        let radii: [CGFloat] = [70, 52, 34, 16]
        for (index, radius) in radii.enumerated() {
            let color: NSColor = index % 2 == 0 ? accent : .black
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
/// share element cookies, so routing is per device). Physical guns are
/// recognized through `GunModel`, so the monitor follows the same
/// classification table as the front end.
@MainActor
final class GunTriggerMonitor {
    private final class Record {
        let device: IOHIDDevice
        let pid: Int32
        let name: String
        var buttons: UInt32 = 0
        /// Owns the device's open/close and callback lifecycle.
        var session: HIDDeviceSession<GunTriggerMonitor>?

        init(device: IOHIDDevice, pid: Int32, name: String) {
            self.device = device
            self.pid = pid
            self.name = name
        }
    }

    /// Every Generic Desktop device; `addDevice` keeps the ones whose PID
    /// `GunModel` classifies as a physical gun. A failed open is ignored
    /// and the monitor keeps running. Lazy so the handlers can capture
    /// self after full initialization.
    private lazy var hidMonitor = HIDDeviceMonitor(
        matching: [kIOHIDDeviceUsagePageKey: 0x01],
        onAttach: { [weak self] device in self?.addDevice(device) },
        onDetach: { [weak self] device in self?.removeDevice(device) }
    )
    private var records: [Record] = []
    private var labels: [Int32: String] = [:]
    private var vendors: [Int32: Int] = [:]

    var onTrigger: ((Int32) -> Void)?
    /// Button 2 (the gun's side button) pressed.
    var onCancel: ((Int32) -> Void)?
    /// The gun's raw aim moved; normalized 0...1, top-left origin.
    var onAim: ((Int32, Double, Double) -> Void)?
    private var aim: [Int32: (x: Double, y: Double)] = [:]
    /// Fired when a gun first attaches, so the overlay can prompt for it.
    var onGunSeen: ((Int32, String) -> Void)?

    func start() {
        hidMonitor.start()
    }

    /// Owners must call `stop()` before releasing the monitor: the HID
    /// callbacks hold an unretained context and the device sessions must
    /// be closed while the monitor is still alive.
    func stop() {
        guard hidMonitor.isRunning else { return }
        hidMonitor.stop()
        for record in records {
            record.session?.close()
            record.session = nil
        }
        records.removeAll()
    }

    private func addDevice(_ device: IOHIDDevice) {
        let pid = IOHIDDeviceInfo.productID(of: device)
        // The filter is PID-only: every Generic Desktop interface of a
        // physical gun (mouse, joystick, keyboard) carries the gun's PID
        // and is opened, while virtual devices and unrelated keyboards
        // and mice are skipped. No USB-location dedupe: a composite gun
        // whose interfaces all report button 1 would raise one trigger
        // per interface (unverified on hardware).
        guard GunModel.classify(pid: pid).isPhysicalGun else { return }
        guard !records.contains(where: { $0.device === device }) else { return }
        let name = IOHIDDeviceInfo.productName(of: device) ?? ""
        let record = Record(device: device, pid: pid, name: name)
        let session = HIDDeviceSession(device: device, owner: self) { owner, snapshot in
            owner.handleValue(device: device, snapshot: snapshot)
        }
        guard session.open() == kIOReturnSuccess else {
            NSLog("OmniEmu calibrator: open failed for %@", name)
            return
        }
        record.session = session
        records.append(record)

        let label = Self.label(forName: name, pid: pid)
        labels[pid] = label
        vendors[pid] = IOHIDDeviceInfo.vendorID(of: device)
        NSLog("OmniEmu calibrator: gun attached %@ (pid=%d)", name, pid)
        onGunSeen?(pid, label)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        guard let index = records.firstIndex(where: { $0.device === device }) else { return }
        let record = records.remove(at: index)
        record.session?.close()
        record.session = nil
        NSLog("OmniEmu calibrator: gun removed %@", record.name)
    }

    private func handleValue(device: IOHIDDevice, snapshot: HIDValueSnapshot) {
        guard let record = records.first(where: { $0.device === device }) else { return }
        if snapshot.usagePage == 0x01, snapshot.usage == 0x30 || snapshot.usage == 0x31,
           let value = snapshot.normalized {
            var point = aim[record.pid] ?? (0.5, 0.5)
            if snapshot.usage == 0x30 { point.x = value } else { point.y = value }
            aim[record.pid] = point
            onAim?(record.pid, point.x, point.y)
            return
        }
        guard snapshot.usagePage == 0x09, snapshot.usage == 1 || snapshot.usage == 2 else { return }
        let bit: UInt32 = 1 << (snapshot.usage - 1)
        if snapshot.intValue != 0 {
            if record.buttons & bit == 0 {
                if snapshot.usage == 1 {
                    onTrigger?(record.pid)
                } else {
                    onCancel?(record.pid)
                }
            }
            record.buttons |= bit
        } else {
            record.buttons &= ~bit
        }
    }

    func vendorID(forPID pid: Int32) -> Int {
        vendors[pid] ?? 0
    }

    func label(forPID pid: Int32) -> String {
        labels[pid] ?? String(localized: "Gun \(String(pid))")
    }

    private static func label(forName name: String, pid: Int32) -> String {
        if let player = GunModel.productPlayer(pid: pid) {
            return String(localized: "Player \(player)")
        }
        // "3A-3H Retro Shooter 1" -> "Gun 1"; fall back to the PID.
        if let suffix = name.split(separator: " ").last, suffix.allSatisfy(\.isNumber) {
            return String(localized: "Gun \(String(suffix))")
        }
        return String(localized: "Gun \(String(pid))")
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
