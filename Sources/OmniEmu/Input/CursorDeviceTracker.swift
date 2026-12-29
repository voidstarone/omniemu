import Foundation
import AppKit
import IOKit.hid
import GunCalibrationLib

/// Tracks a cursor per USB/HID pointer device (light guns presenting as
/// mice or joysticks, touchscreens) via IOKit HID. Owns the device
/// registry and routes each device's input to its cursor; the parts with
/// their own reasons to change live elsewhere:
///
/// - `HIDDeviceMonitor`: the IOHIDManager lifecycle.
/// - `PointerAttachPolicy` / `PointerDeviceClassifier`: which devices get
///   a cursor and which of their elements drive it.
/// - `PointerAxis` / `AxisNormalizer` / `AxisFilter`: axis maths.
/// - `AxisPoller`: off-main axis reads.
/// - `SystemCursorPinner`: keeping gun aim off the macOS pointer.
/// - `GunPlayerClassifier`: player identity.
@MainActor
final class CursorDeviceTracker {
    final class DeviceRecord {
        let device: IOHIDDevice
        let id: UInt64
        let name: String
        /// USB product ID; the RetroShooter player switch keeps the PID
        /// stable per gun, so it keys the persisted player classification.
        let pid: Int32
        /// The axis elements, read by the poller.
        let xElement: IOHIDElement?
        let yElement: IOHIDElement?
        /// Axis state (range, mode, position, noise filter); nil for an
        /// axis the device lacks. Fresh on attach, so a re-plugged gun
        /// starts at its true position.
        var xAxis: PointerAxis?
        var yAxis: PointerAxis?
        /// Cookies of the routed elements (axes and buttons). Cookies are
        /// unique per device, not globally, so routing is scoped to this
        /// record instead of a process-wide map (two identical guns share
        /// cookie values).
        let elementCookies: Set<UInt32>
        var buttons: UInt32 = 0
        /// Set on a primary-button press and consumed by `pollTriggers`;
        /// kept on the record so axis updates between frames cannot clear it.
        var triggerArmed = false
        /// Device report time of the press that armed the trigger.
        var triggerTime: TimeInterval?
        /// Owns the device's open/close and callback lifecycle.
        var session: HIDDeviceSession<CursorDeviceTracker>?
        /// Player number from the gun's switch (1/2), nil until observed
        /// or restored from the store.
        var player: Int?
        /// Logs the first input event this device delivers, so a gun that
        /// registers but never streams is visible in the console.
        var didLogInput = false
        /// Set once this device's axis values arrive through the runloop
        /// input callback; polling is then stopped for it so one report
        /// never feeds the filter twice.
        var axesDeliveredByCallback = false

        init(device: IOHIDDevice, id: UInt64, name: String, pid: Int32,
             xElement: IOHIDElement?, yElement: IOHIDElement?,
             xAxis: PointerAxis?, yAxis: PointerAxis?,
             elementCookies: Set<UInt32>) {
            self.device = device
            self.id = id
            self.name = name
            self.pid = pid
            self.xElement = xElement
            self.yElement = yElement
            self.xAxis = xAxis
            self.yAxis = yAxis
            self.elementCookies = elementCookies
        }

        /// Normalized cursor position, top-left origin; centred on an axis
        /// the device lacks or that has not reported yet.
        var x: Double { xAxis?.position ?? 0.5 }
        var y: Double { yAxis?.position ?? 0.5 }

        subscript(axis axis: PointerInputKind.Axis) -> PointerAxis? {
            get {
                switch axis {
                case .x: return xAxis
                case .y: return yAxis
                }
            }
            set {
                switch axis {
                case .x: xAxis = newValue
                case .y: yAxis = newValue
                }
            }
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

    private var devices: [UInt64: DeviceRecord] = [:]
    /// Matches every device with a Generic Desktop usage. That includes
    /// keyboards (Generic Desktop / Keyboard); they, and every other
    /// device without X/Y pointer axes, are dropped in `addDevice` by the
    /// element classification. Lazy so the handlers can capture self
    /// after full initialization.
    private lazy var monitor = HIDDeviceMonitor(
        matching: [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop],
        requestsListenAccess: true,
        openFailurePolicy: .keepRunning,
        onAttach: { [weak self] device in self?.addDevice(device) },
        onDetach: { [weak self] device in self?.removeDevice(device) }
    )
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
    var pinSystemCursor: Bool
    private let cursorPinner: SystemCursorPinner
    /// True in virtual-HID daemon mode: the daemon seizes the real guns,
    /// so they must not be opened here; the virtual devices (PIDs
    /// 0x6001/0x6002) provide the crosshairs instead.
    private var ignoreRealGunPIDs: Bool
    private let classifier: GunPlayerClassifier?
    private let uptime: () -> TimeInterval

    /// 125 Hz device rate: 8 ms reads a fresh value most ticks without
    /// burning the runloop.
    private static let axisPollRateHz: Double = 125

    /// - Parameter currentCursorLocation: Where the system cursor is right
    ///   now, in Quartz global coordinates; nil when it cannot be read.
    ///   Injected so the pin decision never depends on remembered state.
    init(pinSystemCursor: Bool, ignoreRealGunPIDs: Bool, classifier: GunPlayerClassifier?,
         uptime: @escaping () -> TimeInterval,
         currentCursorLocation: @escaping () -> CGPoint?) {
        self.pinSystemCursor = pinSystemCursor
        self.ignoreRealGunPIDs = ignoreRealGunPIDs
        self.classifier = classifier
        self.uptime = uptime
        self.cursorPinner = SystemCursorPinner(currentCursorLocation: currentCursorLocation)
    }

    /// Pure snapshot of every tracked device cursor, ordered by device id.
    var cursors: [CursorState] {
        devices.values.sorted(by: { $0.id < $1.id }).map { record in
            CursorState(id: record.id, name: record.name, x: record.x, y: record.y,
                        buttons: record.buttons, triggerArmed: record.triggerArmed,
                        triggerTime: record.triggerArmed ? record.triggerTime : nil,
                        player: record.player)
        }
    }

    /// Owners must call `stop()` before releasing the tracker: the HID
    /// callbacks hold unretained contexts and the device sessions must be
    /// closed while the tracker is still alive.
    func start() {
        guard !monitor.isRunning else { return }
        let openResult = monitor.start()
        if openResult != kIOReturnSuccess {
            // Typically the Input Monitoring permission was denied or the
            // prompt was dismissed: no matching callbacks will ever fire.
            NSLog("OmniEmu cursor manager open failed (%#x) — Input Monitoring may be denied", openResult)
        }
        axisPoller.start()
    }

    func stop() {
        axisPoller.stop()
        monitor.stop()
        // Devices were opened directly, so the manager does not close them.
        for record in devices.values {
            closeDevice(record)
        }
        devices.removeAll()
    }

    /// Switches between the real guns and the driver's virtual ones,
    /// looking at every connected device again.
    func setIgnoresRealGuns(_ ignores: Bool) {
        guard ignores != ignoreRealGunPIDs else { return }
        ignoreRealGunPIDs = ignores
        guard monitor.isRunning else { return }
        let removed = Array(devices.values)
        stop()
        removed.forEach(reportDetached)
        onCursorsChanged?()
        start()
    }

    private func reportDetached(_ record: DeviceRecord) {
        guard PointerAttachPolicy.isGun(pid: record.pid) else { return }
        onGunDetached?(GunDetachEvent(id: record.id, pid: record.pid,
                                      locationID: IOHIDDeviceInfo.locationID(of: record.device)))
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

    /// Attach pipeline: identity checks, element classification, open,
    /// register. Each step logs its own rejection.
    private func addDevice(_ device: IOHIDDevice) {
        let id = IOHIDDeviceInfo.registryID(of: device, locationFallback: true)
        guard devices[id] == nil, passesInterfaceCheck(device) else { return }
        guard let elements = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] else {
            return
        }
        let pid = IOHIDDeviceInfo.productID(of: device)
        guard passesGunCheck(device, pid: pid) else { return }
        // The daemon writes player assignments into the shared store;
        // re-read when a virtual device attaches so its player is fresh.
        if GunModel.virtualGunMousePIDs.contains(pid), classifier != nil {
            classifier?.reload()
        }
        let name = IOHIDDeviceInfo.productName(of: device) ?? "Pointer \(devices.count + 1)"
        guard let record = makeRecord(device: device, id: id, name: name, pid: pid, elements: elements),
              openSession(for: record) else { return }
        register(record)
    }

    /// Gamepads and second interfaces of an already tracked composite
    /// device never get a cursor.
    private func passesInterfaceCheck(_ device: IOHIDDevice) -> Bool {
        let rejection = PointerAttachPolicy.interfaceRejection(
            primaryUsage: IOHIDDeviceInfo.primaryUsage(of: device),
            locationID: IOHIDDeviceInfo.locationID(of: device),
            trackedLocationIDs: devices.values.map { IOHIDDeviceInfo.locationID(of: $0.device) }
        )
        switch rejection {
        case nil:
            return true
        case .duplicateInterface:
            NSLog("OmniEmu cursor skip (duplicate interface): %@", IOHIDDeviceInfo.productName(of: device) ?? "Pointer")
            return false
        case .gamepad, .daemonSeizedGun, .virtualGunStick:
            return false
        }
    }

    /// Real guns the daemon owns and the virtual joysticks never get a
    /// cursor: one gun must not grow two crosshairs (the LocationID
    /// dedupe in `passesInterfaceCheck` is a second guard).
    private func passesGunCheck(_ device: IOHIDDevice, pid: Int32) -> Bool {
        switch PointerAttachPolicy.gunRejection(pid: pid, ignoreRealGunPIDs: ignoreRealGunPIDs) {
        case nil:
            return true
        case .daemonSeizedGun:
            NSLog("OmniEmu cursor skip (daemon-seized gun): %@", IOHIDDeviceInfo.productName(of: device) ?? "gun")
            return false
        case .virtualGunStick, .gamepad, .duplicateInterface:
            return false
        }
    }

    /// Classifies the device's elements; nil for a device that gets no
    /// device cursor.
    private func makeRecord(device: IOHIDDevice, id: UInt64, name: String, pid: Int32,
                            elements: [IOHIDElement]) -> DeviceRecord? {
        let descriptions = elements.map { HIDElementDescription($0) }
        let layout = PointerDeviceClassifier.layout(of: descriptions)
        switch layout.tracking {
        case .notAPointer:
            return nil
        case .relativeOnly:
            // Relative-only pointers (mice) are tracked through the system
            // cursor: raw HID deltas cannot reconstruct an absolute screen
            // position, and the OS already tracks them precisely.
            NSLog("OmniEmu cursor skip (relative-only): %@", name)
            return nil
        case .tracked:
            break
        }
        let record = DeviceRecord(
            device: device, id: id, name: name, pid: pid,
            xElement: layout.x.map { elements[$0.elementIndex] },
            yElement: layout.y.map { elements[$0.elementIndex] },
            xAxis: layout.x.map { PointerAxis($0, invertsRelativeDeltas: false) },
            yAxis: layout.y.map { PointerAxis($0, invertsRelativeDeltas: true) },
            elementCookies: Set(layout.routedElementIndices.map { descriptions[$0].cookie })
        )
        record.player = classifier?.player(forPID: pid)
        return record
    }

    /// Opens the device without seizing it; false (logged) on failure.
    private func openSession(for record: DeviceRecord) -> Bool {
        let device = record.device
        let session = HIDDeviceSession(device: device, owner: self) { owner, snapshot in
            owner.handleValue(device: device, snapshot: snapshot)
        }
        guard session.open() == kIOReturnSuccess else {
            NSLog("Cursor device open failed: %@", record.name)
            return false
        }
        record.session = session
        return true
    }

    private func register(_ record: DeviceRecord) {
        devices[record.id] = record
        axisPoller.register(id: record.id, device: record.device,
                            xElement: record.xElement, yElement: record.yElement)
        onCursorsChanged?()
        if PointerAttachPolicy.isGun(pid: record.pid) {
            onGunAttached?(GunAttachEvent(id: record.id, name: record.name, pid: record.pid,
                                          locationID: IOHIDDeviceInfo.locationID(of: record.device),
                                          player: record.player))
        }
        NSLog("Cursor device attached: %@", record.name)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        // Use the ID captured at attach time; re-deriving it could produce a
        // different random fallback and leave the record behind forever.
        guard let record = record(for: device) else { return }
        devices.removeValue(forKey: record.id)
        // Stop polling before the session closes: unregister returns only
        // once no poll tick is reading this device, so a concurrent
        // GetValue cannot race the close.
        axisPoller.unregister(id: record.id)
        closeDevice(record)
        reportDetached(record)
        onCursorsChanged?()
        NSLog("Cursor device removed: %@", record.name)
    }

    private func record(for device: IOHIDDevice) -> DeviceRecord? {
        devices.values.first(where: { $0.device === device })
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
        let now = uptime()
        var changed = false
        for (id, sample) in samples {
            guard let record = devices[id] else { continue }
            if let raw = sample.x, applyPolled(raw, to: .x, of: record, time: now) {
                changed = true
            }
            if let raw = sample.y, applyPolled(raw, to: .y, of: record, time: now) {
                changed = true
            }
        }
        if changed {
            pinCursorIfNeeded()
            onCursorsChanged?()
        }
    }

    /// True when the polled value moved the cursor.
    private func applyPolled(_ raw: Int, to axis: PointerInputKind.Axis, of record: DeviceRecord,
                             time: Double) -> Bool {
        guard let before = record[axis: axis]?.position else { return false }
        record[axis: axis]?.apply(raw, time: time)
        guard record[axis: axis]?.position != before else { return false }
        logFirstInput(record)
        return true
    }

    private func logFirstInput(_ record: DeviceRecord) {
        guard !record.didLogInput else { return }
        record.didLogInput = true
        NSLog("OmniEmu cursor input: %@ x=%.4f y=%.4f", record.name, record.x, record.y)
    }

    private func handleValue(device: IOHIDDevice, snapshot: HIDValueSnapshot) {
        // Two identical guns share every element cookie value, so routing
        // must start from the source device the session was registered on;
        // the cookie only confirms the element belongs to this record's
        // registered set (its mouse axes, not a second collection's).
        guard let record = record(for: device) else { return }
        let kind = PointerInputKind(usagePage: snapshot.usagePage, usage: snapshot.usage)
        guard record.elementCookies.contains(snapshot.cookie) else {
            // Keyboard usages lie outside the registered set and carry the
            // gun's player switch.
            if kind == .keyboard, snapshot.intValue != 0 {
                classifyPlayerSwitch(usage: snapshot.usage, of: record)
            }
            return
        }
        switch kind {
        case .axis(let axis):
            applyCallbackAxis(axis, raw: snapshot.intValue, of: record)
        case .button(let number):
            applyButton(number, pressed: snapshot.intValue != 0, at: snapshot.uptime, of: record)
        case .otherButton, .keyboard, .other:
            break
        }
        onCursorsChanged?()
    }

    /// Distinctive keys from a player's key set identify the gun's DIP
    /// switch position directly.
    private func classifyPlayerSwitch(usage: UInt32, of record: DeviceRecord) {
        guard let player = classifier?.classify(keyboardUsage: usage, pid: record.pid, name: record.name) else {
            return
        }
        record.player = player
        onCursorsChanged?()
    }

    private func applyCallbackAxis(_ axis: PointerInputKind.Axis, raw: Int, of record: DeviceRecord) {
        guard record[axis: axis] != nil else { return }
        // Axes arriving through the callback make polling redundant for
        // this device: drop the poll target so one report never feeds the
        // filter twice.
        if !record.axesDeliveredByCallback {
            record.axesDeliveredByCallback = true
            axisPoller.unregister(id: record.id)
        }
        record[axis: axis]?.apply(raw, time: uptime())
        pinCursorIfNeeded()
        logFirstInput(record)
    }

    private func applyButton(_ number: UInt32, pressed: Bool, at time: TimeInterval, of record: DeviceRecord) {
        let bit: UInt32 = 1 << (number - 1)
        guard pressed else {
            record.buttons &= ~bit
            return
        }
        record.buttons |= bit
        // Only the primary button is a trigger. Secondary buttons belong
        // to gamepad handling (right button = filter mode toggle) and must
        // not double as gun triggers. Arming happens here, on the press
        // event, so snapshot rebuilds stay pure.
        guard number == PointerInputKind.triggerButton else { return }
        record.triggerArmed = true
        record.triggerTime = time
        if PointerAttachPolicy.isGun(pid: record.pid) {
            onGunTriggerPressed?(GunTriggerEvent(id: record.id, pid: record.pid, player: record.player))
        }
    }

    private func pinCursorIfNeeded() {
        guard pinSystemCursor else { return }
        cursorPinner.pinIfNeeded()
    }
}
