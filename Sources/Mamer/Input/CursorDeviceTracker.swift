import Foundation
import AppKit
import IOKit.hid
import GunCalibrationLib

/// Velocity-adaptive low-pass filter (one-euro filter) for noisy absolute
/// axis values. Slow aim is smoothed tightly; fast sweeps pass through
/// with little lag because the cutoff rises with measured speed.
struct AxisFilter {
    /// Cutoff at rest, Hz. Lower = smoother crosshair on fine aim.
    private let minCutoff: Double
    /// Speed gain: how much the cutoff rises per unit of filtered
    /// derivative. Higher = less lag on flicks, more noise let through.
    private let beta: Double
    /// Cutoff of the derivative low-pass, Hz. Higher = noisier speed
    /// estimate but faster response to direction changes.
    private let derivativeCutoff: Double

    private var filtered: Double?
    private var previousRaw: Double?
    private var previousTime: Double?
    private var previousDerivative: Double = 0

    init(minCutoff: Double = 1.0, beta: Double = 0.4, derivativeCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    /// Returns the filtered value for one raw sample. The first sample
    /// after init/reset passes through unchanged so a fresh device starts
    /// at its true position instead of easing in from 0.
    mutating func apply(raw: Double, time: Double) -> Double {
        guard let filtered, let previousRaw, let previousTime else {
            self.filtered = raw
            self.previousRaw = raw
            self.previousTime = time
            self.previousDerivative = 0
            return raw
        }
        var dt = time - previousTime
        dt = Swift.min(Swift.max(dt, 1.0 / 1000.0), 0.1)
        let derivative = lowPass(value: (raw - previousRaw) / dt,
                                 previous: previousDerivative,
                                 dt: dt, cutoff: derivativeCutoff)
        let cutoff = minCutoff + beta * abs(derivative)
        let result = lowPass(value: raw, previous: filtered, dt: dt, cutoff: cutoff)
        self.filtered = result
        self.previousRaw = raw
        self.previousTime = time
        self.previousDerivative = derivative
        return result
    }

    /// Exponential low-pass with a time-constant derived from the cutoff,
    /// so results are independent of the sample rate.
    private func lowPass(value: Double, previous: Double, dt: Double, cutoff: Double) -> Double {
        let alpha = 1.0 - exp(-2.0 * Double.pi * cutoff * dt)
        return previous + alpha * (value - previous)
    }
}

/// Polls `IOHIDDeviceGetValue` on a dedicated queue. HIDDriverKit never
/// delivers the virtual mice's axis elements through the runloop input
/// callback, so axes must be read; each read is a synchronous UserClient
/// round-trip into the dext, which on the main runloop makes ticks
/// irregular whenever AppKit is busy — the crosshair stutters. Reading
/// off-main keeps the main actor free for drawing, and raw samples hop
/// over in one batch per tick.
///
/// Non-isolated on purpose: it owns its device/element registry behind a
/// lock, so the main actor never blocks on HID IPC.
final class AxisPoller {
    private struct Target {
        let id: UInt64
        let device: IOHIDDevice
        let xElement: IOHIDElement?
        let yElement: IOHIDElement?
    }

    private let queue = DispatchQueue(label: "com.tlee.Mamer.axisPoll", qos: .userInteractive)
    private let lock = NSLock()
    private var targets: [UInt64: Target] = [:]
    private var timer: DispatchSourceTimer?
    private let rateHz: Double
    private let onSamples: @MainActor ([UInt64: (x: Int?, y: Int?)]) -> Void

    init(rateHz: Double, onSamples: @escaping @MainActor ([UInt64: (x: Int?, y: Int?)]) -> Void) {
        self.rateHz = rateHz
        self.onSamples = onSamples
    }

    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / rateHz, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        lock.lock()
        targets.removeAll()
        lock.unlock()
    }

    func register(id: UInt64, device: IOHIDDevice, xElement: IOHIDElement?, yElement: IOHIDElement?) {
        lock.lock()
        targets[id] = Target(id: id, device: device, xElement: xElement, yElement: yElement)
        lock.unlock()
    }

    func unregister(id: UInt64) {
        lock.lock()
        targets.removeValue(forKey: id)
        lock.unlock()
    }

    private func tick() {
        lock.lock()
        let targets = Array(self.targets.values)
        lock.unlock()
        guard !targets.isEmpty else { return }
        var samples: [UInt64: (x: Int?, y: Int?)] = [:]
        samples.reserveCapacity(targets.count)
        for target in targets {
            samples[target.id] = (readRaw(device: target.device, element: target.xElement),
                                  readRaw(device: target.device, element: target.yElement))
        }
        Task { @MainActor [onSamples] in
            onSamples(samples)
        }
    }

    private func readRaw(device: IOHIDDevice, element: IOHIDElement?) -> Int? {
        guard let element else { return nil }
        let pointer = UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        guard IOHIDDeviceGetValue(device, element, pointer) == kIOReturnSuccess else { return nil }
        return IOHIDValueGetIntegerValue(pointer.pointee.takeUnretainedValue())
    }
}

/// A physical gun the HID pipeline attached, with the identity the LED
/// ambience controller needs to find the gun's serial port and player.
struct GunAttachEvent: Equatable, Sendable {
    let id: UInt64
    let name: String
    let pid: Int32
    let locationID: UInt64?
    let player: Int?
}

/// A physical gun the HID pipeline removed.
struct GunDetachEvent: Equatable, Sendable {
    let id: UInt64
    let pid: Int32
    let locationID: UInt64?
}

/// A trigger press on a tracked gun. Delivered on every press, not only
/// when a consumer polls, so it fires even outside cabinet mode.
struct GunTriggerEvent: Equatable, Sendable {
    let id: UInt64
    let pid: Int32
    let player: Int?
}

/// Enumerates every USB/HID pointer device (mice, light guns presenting
/// as mice or joysticks) and tracks a cursor per device via IOKit HID
/// Manager. Owns the device registry, axis polling, per-device input
/// handling and system-cursor pinning; player classification is delegated
/// to `GunPlayerClassifier`.
@MainActor
final class CursorDeviceTracker {
    final class DeviceRecord {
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
        /// Set on a primary-button press and consumed by `pollTriggers`;
        /// kept on the record so axis updates between frames cannot clear it.
        var triggerArmed = false
        /// Relative-mode devices (mice) report deltas; absolute devices
        /// (guns) report positions. Heuristic: large logical range means
        /// absolute.
        var xAbsolute: Bool = true
        var yAbsolute: Bool = true
        /// Owns the device's open/close and callback lifecycle.
        var session: HIDDeviceSession<CursorDeviceTracker>?
        /// Player number from the gun's switch (1/2), nil until observed
        /// or restored from the store.
        var player: Int?
        /// Logs the first input event this device delivers, so a gun that
        /// registers but never streams is visible in the console.
        var didLogInput = false
        /// Per-axis noise filters for absolute devices. Fresh on attach so
        /// a re-plugged gun starts at its true position.
        var xFilter = AxisFilter()
        var yFilter = AxisFilter()
        /// Set once this device's axis values arrive through the runloop
        /// input callback; polling is then stopped for it so one report
        /// never feeds the filter twice.
        var axesDeliveredByCallback = false

        init(device: IOHIDDevice, id: UInt64, name: String, pid: Int32) {
            self.device = device
            self.id = id
            self.name = name
            self.pid = pid
        }
    }

    /// Fired whenever the device cursor snapshot changed. Classification
    /// also fires it, so consumers repaint player labels immediately.
    var onCursorsChanged: (() -> Void)?

    /// Gun lifecycle and trigger callbacks for subsystems that act on the
    /// physical guns (LED display) rather than cursor state.
    var onGunAttached: ((GunAttachEvent) -> Void)?
    var onGunDetached: ((GunDetachEvent) -> Void)?
    var onGunTriggerPressed: ((GunTriggerEvent) -> Void)?

    private var manager: IOHIDManager?
    private var devices: [UInt64: DeviceRecord] = [:]
    /// HIDDriverKit never delivers axis element values of the virtual
    /// mice through the runloop input callback (buttons arrive, axes do
    /// not), so axes are read by polling `IOHIDDeviceGetValue` from a
    /// dedicated queue. The callback keeps handling buttons and the guns'
    /// keyboard usages. Lazy so the poller's callback can capture self
    /// after full initialization.
    private lazy var axisPoller = AxisPoller(rateHz: Self.axisPollRateHz) { [weak self] samples in
        self?.applyPolledSamples(samples)
    }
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
    private let classifier: GunPlayerClassifier?

    private static let axisPollRateHz: Double = 125
    /// Scale applied to relative axis deltas before normalizing.
    private static let relativeDeltaScale: Double = 0.004

    init(pinSystemCursor: Bool, ignoreRealGunPIDs: Bool, classifier: GunPlayerClassifier?) {
        self.pinSystemCursor = pinSystemCursor
        self.ignoreRealGunPIDs = ignoreRealGunPIDs
        self.classifier = classifier
    }

    /// Pure snapshot of every tracked device cursor, ordered by device id.
    var cursors: [CursorState] {
        devices.values.sorted(by: { $0.id < $1.id }).map { record in
            CursorState(id: record.id, name: record.name, x: record.x, y: record.y,
                        buttons: record.buttons, triggerArmed: record.triggerArmed,
                        player: record.player)
        }
    }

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
            let tracker = Unmanaged<CursorDeviceTracker>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in tracker.addDevice(device) }
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let tracker = Unmanaged<CursorDeviceTracker>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in tracker.removeDevice(device) }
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
        axisPoller.start()
    }

    func stop() {
        axisPoller.stop()
        if let manager {
            // Drop the unretained context before closing so a callback can
            // never fire against a deallocated tracker.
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
        lastPinPoint = nil
    }

    // MARK: - Trigger arming

    /// Discards trigger presses accumulated while no consumer was polling
    /// (outside cabinet mode). Without this, the press that enters cabinet
    /// mode — or any earlier click or gun pull — is consumed by the first
    /// `pollTriggers` after entry and launches the game under the cursor.
    func clearArmedTriggers() {
        for record in devices.values {
            record.triggerArmed = false
        }
    }

    /// Consumes the armed flag after `pollTriggers` delivered the state.
    func disarmTrigger(id: UInt64) {
        devices[id]?.triggerArmed = false
    }

    // MARK: - Device attach/detach

    private func addDevice(_ device: IOHIDDevice) {
        guard manager != nil else { return }
        let id = IOHIDDeviceInfo.registryID(of: device, locationFallback: true)
        guard devices[id] == nil else { return }
        // Gamepads (PrimaryUsage 5) expose absolute joystick axes; they are
        // gamepad sources, not pointers, and must never grow a crosshair.
        // HIDGamepadSource seizes them, so a cursor record here would sit
        // dead while the pad still navigates.
        guard IOHIDDeviceInfo.primaryUsage(of: device) != 5 else { return }
        // Composite guns expose several HID interfaces (mouse + joystick)
        // for one physical device; each lands here as its own IOHIDDevice.
        // Dedupe by USB location so one gun cannot produce two crosshairs.
        let locationID = IOHIDDeviceInfo.locationID(of: device)
        guard locationID == nil || !devices.values.contains(where: { IOHIDDeviceInfo.locationID(of: $0.device) == locationID }) else {
            NSLog("Mamer cursor skip (duplicate interface): %@", IOHIDDeviceInfo.productName(of: device) ?? "Pointer")
            return
        }

        guard let elements = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] else {
            return
        }

        let pid = IOHIDDeviceInfo.productID(of: device)
        // Virtual-HID mode: the gun-daemon seizes the real guns, so they
        // must not be opened here; the virtual devices feed the
        // crosshairs instead. Virtual joysticks are always skipped so a
        // gun never grows two crosshairs (the LocationID dedupe below is
        // a second guard).
        if ignoreRealGunPIDs, GunModel.seizedPIDs.contains(pid) {
            NSLog("Mamer cursor skip (daemon-seized gun): %@", IOHIDDeviceInfo.productName(of: device) ?? "gun")
            return
        }
        if GunModel.virtualGunStickPIDs.contains(pid) {
            return
        }
        // The daemon writes player assignments into the shared store;
        // re-read when a virtual device attaches so its player is fresh.
        if GunModel.virtualGunMousePIDs.contains(pid), classifier != nil {
            classifier?.reload()
        }

        let record = DeviceRecord(
            device: device,
            id: id,
            name: IOHIDDeviceInfo.productName(of: device) ?? "Pointer \(devices.count + 1)",
            pid: pid
        )
        record.player = classifier?.player(forPID: record.pid)

        for element in elements {
            let usagePage = IOHIDElementGetUsagePage(element)
            let usage = IOHIDElementGetUsage(element)
            if usagePage == 0x01 {
                if usage == 0x30, record.xElement == nil {
                    record.xElement = element
                    record.xAbsolute = IOHIDDeviceInfo.isAbsolute(element)
                } else if usage == 0x31, record.yElement == nil {
                    record.yElement = element
                    record.yAbsolute = IOHIDDeviceInfo.isAbsolute(element)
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

        let session = HIDDeviceSession(device: device, owner: self) { owner, snapshot in
            owner.handleValue(device: device, snapshot: snapshot)
        }
        guard session.open() == kIOReturnSuccess else {
            NSLog("Cursor device open failed: %@", record.name)
            return
        }
        record.session = session
        devices[id] = record
        record.elementCookies = Set(record.buttonElements.map { IOHIDElementGetCookie($0) })
        if let x = record.xElement { record.elementCookies.insert(IOHIDElementGetCookie(x)) }
        if let y = record.yElement { record.elementCookies.insert(IOHIDElementGetCookie(y)) }
        axisPoller.register(id: id, device: device, xElement: record.xElement, yElement: record.yElement)

        onCursorsChanged?()
        if Self.isGun(pid: pid) {
            onGunAttached?(GunAttachEvent(id: id, name: record.name, pid: pid,
                                          locationID: locationID, player: record.player))
        }
        NSLog("Cursor device attached: %@", record.name)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        // Use the ID captured at attach time; re-deriving it could produce a
        // different random fallback and leave the record behind forever.
        guard let id = devices.first(where: { $0.value.device === device })?.key,
              let record = devices.removeValue(forKey: id) else { return }
        // Stop polling before the session closes so a concurrent GetValue
        // never races the close.
        axisPoller.unregister(id: id)
        closeDevice(record)
        if Self.isGun(pid: record.pid) {
            onGunDetached?(GunDetachEvent(id: id, pid: record.pid,
                                          locationID: IOHIDDeviceInfo.locationID(of: device)))
        }
        onCursorsChanged?()
        NSLog("Cursor device removed: %@", record.name)
    }

    /// PIDs the LED ambience layer cares about: physical guns and the
    /// virtual mice that stand in for them under virtual-HID mode.
    private static func isGun(pid: Int32) -> Bool {
        GunModel.seizedPIDs.contains(pid) || GunModel.virtualGunMousePIDs.contains(pid)
    }

    private func closeDevice(_ record: DeviceRecord) {
        record.session?.close()
        record.session = nil
    }

    // MARK: - Input handling

    /// Applies one batch of raw samples read by the axis poller. Runs on
    /// the main actor; the samples arrived off-main so no HID IPC happens
    /// here.
    private func applyPolledSamples(_ samples: [UInt64: (x: Int?, y: Int?)]) {
        guard !samples.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var changed = false
        for (id, sample) in samples {
            guard let record = devices[id] else { continue }
            if let raw = sample.x, let element = record.xElement {
                let before = record.x
                applyAxis(value: raw, element: element, absolute: record.xAbsolute,
                          to: &record.x, invert: false, filter: &record.xFilter, time: now)
                if record.x != before {
                    changed = true
                    logFirstInput(record)
                }
            }
            if let raw = sample.y, let element = record.yElement {
                let before = record.y
                applyAxis(value: raw, element: element, absolute: record.yAbsolute,
                          to: &record.y, invert: true, filter: &record.yFilter, time: now)
                if record.y != before {
                    changed = true
                    logFirstInput(record)
                }
            }
        }
        if changed {
            pinCursorIfNeeded()
            onCursorsChanged?()
        }
    }

    private func logFirstInput(_ record: DeviceRecord) {
        guard !record.didLogInput else { return }
        record.didLogInput = true
        NSLog("Mamer cursor input: %@ x=%.4f y=%.4f", record.name, record.x, record.y)
    }

    private func handleValue(device: IOHIDDevice, snapshot: HIDValueSnapshot) {
        let cookie = snapshot.cookie
        let usagePage = snapshot.usagePage
        let usage = snapshot.usage
        let intValue = snapshot.intValue
        // Two identical guns share every element cookie value, so routing
        // must start from the source device the session was registered on;
        // the cookie only confirms the element belongs to this record's
        // registered set (its mouse axes, not a second collection's).
        guard let record = devices.values.first(where: { $0.device === device }),
              record.elementCookies.contains(cookie) else {
            // Keyboard usages lie outside the registered set and carry the
            // gun's player switch: distinctive keys from a player's key set
            // identify the DIP position directly.
            if usagePage == 0x07, intValue != 0,
               let record = devices.values.first(where: { $0.device === device }) {
                if let player = classifier?.classify(
                    keyboardUsage: usage,
                    pid: record.pid,
                    name: record.name
                ) {
                    record.player = player
                    onCursorsChanged?()
                }
            }
            return
        }

        if usagePage == 0x01, usage == 0x30, let element = record.xElement {
            // Axes arriving through the callback make polling redundant
            // for this device: drop the poll target so one report never
            // feeds the filter twice.
            if !record.axesDeliveredByCallback {
                record.axesDeliveredByCallback = true
                axisPoller.unregister(id: record.id)
            }
            applyAxis(value: intValue, element: element, absolute: record.xAbsolute,
                      to: &record.x, invert: false, filter: &record.xFilter,
                      time: ProcessInfo.processInfo.systemUptime)
            pinCursorIfNeeded()
            logFirstInput(record)
        } else if usagePage == 0x01, usage == 0x31, let element = record.yElement {
            if !record.axesDeliveredByCallback {
                record.axesDeliveredByCallback = true
                axisPoller.unregister(id: record.id)
            }
            applyAxis(value: intValue, element: element, absolute: record.yAbsolute,
                      to: &record.y, invert: true, filter: &record.yFilter,
                      time: ProcessInfo.processInfo.systemUptime)
            pinCursorIfNeeded()
            logFirstInput(record)
        } else if usagePage == 0x09, usage >= 1, usage <= 32 {
            let bit: UInt32 = 1 << (usage - 1)
            if intValue != 0 {
                record.buttons |= bit
                // Only the primary button (usage 1) is a trigger. Secondary
                // buttons belong to gamepad handling (right button = filter
                // mode toggle) and must not double as gun triggers. Arming
                // happens here, on the press event, so snapshot rebuilds
                // stay pure.
                if usage == 1 {
                    record.triggerArmed = true
                    if Self.isGun(pid: record.pid) {
                        onGunTriggerPressed?(GunTriggerEvent(id: record.id, pid: record.pid,
                                                             player: record.player))
                    }
                }
            } else {
                record.buttons &= ~bit
            }
        }
        onCursorsChanged?()
    }

    /// Guns are absolute mice, so macOS moves the system cursor on every
    /// report. Warp it back to a fixed, out-of-the-way point on the
    /// primary screen's right edge (clear of hot corners, menu bar and
    /// dock). Skipped when the cursor already sits at the pin point, so a
    /// stream of gun reports warps once and a trackpad can retake the
    /// cursor between movements.
    private func pinCursorIfNeeded() {
        // NSScreen.main is the key-window screen, not the primary display;
        // use the primary screen so the pin point is stable.
        guard pinSystemCursor, let screen = NSScreen.screens.first else { return }
        let frame = screen.frame
        // Quartz global coordinates: origin at the primary screen's top-left.
        let point = CGPoint(x: frame.maxX - 16, y: frame.height / 2)
        guard point != lastPinPoint else { return }
        CGWarpMouseCursorPosition(point)
        lastPinPoint = point
    }

    /// Normalized positions use top-left origin. HID relative deltas are
    /// bottom-up (positive Y = up), so Y deltas are inverted. Absolute
    /// values pass through the record's noise filter (unused for
    /// relative axes).
    private func applyAxis(value: Int, element: IOHIDElement, absolute: Bool,
                           to position: inout Double, invert: Bool,
                           filter: inout AxisFilter, time: Double) {
        let logicalMin = Double(IOHIDElementGetLogicalMin(element))
        let logicalMax = Double(IOHIDElementGetLogicalMax(element))
        guard logicalMax > logicalMin else { return }
        if absolute {
            // Absolute devices (light guns, touchscreens) report top-left origin.
            let raw = (Double(value) - logicalMin) / (logicalMax - logicalMin)
            position = filter.apply(raw: raw, time: time)
        } else {
            let range = logicalMax - logicalMin
            let scale = range > 0 ? Self.relativeDeltaScale / range : 0.001
            position += Double(value) * scale * (invert ? -1 : 1)
        }
        position = Swift.min(Swift.max(position, 0), 1)
    }
}
