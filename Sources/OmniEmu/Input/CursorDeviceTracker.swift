import Clocks
import Foundation
import GunCalibrationLib
import HIDAccess

/// Tracks a cursor per USB/HID pointer device (light guns presenting as
/// mice or joysticks, touchscreens) via IOKit HID. Owns the device
/// registry and routes each device's input to its cursor; the parts with
/// their own reasons to change live elsewhere:
///
/// - `HIDDeviceAccessing`: which devices there are, and their input.
/// - `PointerAttachPolicy` / `PointerDeviceClassifier`: which devices get
///   a cursor and which of their elements drive it.
/// - `PointerAxis` / `AxisNormalizer` / `AxisFilter`: axis maths.
/// - `AxisPolling`: off-main axis reads.
/// - `CursorPinning`: keeping gun aim off the macOS pointer.
/// - `GunPlayerClassifier`: player identity.
@MainActor
final class CursorDeviceTracker {
    @MainActor
    final class DeviceRecord {
        let device: HIDDevice
        let id: UInt64
        let name: String
        /// USB product ID; the RetroShooter player switch keeps the PID
        /// stable per gun, so it keys the persisted player classification.
        let pid: Int32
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

        init(device: HIDDevice, id: UInt64, name: String, pid: Int32,
             xAxis: PointerAxis?, yAxis: PointerAxis?,
             elementCookies: Set<UInt32>) {
            self.device = device
            self.id = id
            self.name = name
            self.pid = pid
            self.xAxis = xAxis
            self.yAxis = yAxis
            self.elementCookies = elementCookies
        }

        var locationID: UInt64? { device.info.usbLocation }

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
    /// Every device of the generic desktop page, keyboards too. Those without
    /// X/Y pointer axes are dropped in `addDevice`.
    private let access: HIDDeviceAccessing
    private let permission: InputMonitoringPermission
    /// HIDDriverKit never delivers axis element values of the virtual
    /// mice through the runloop input callback (buttons arrive, axes do
    /// not), so axes are polled as well. The callback keeps handling buttons
    /// and the guns' keyboard usages.
    private let axisPoller: AxisPolling
    /// Warp the system cursor to a safe spot whenever a gun reports
    /// movement, so gun aim never drags the macOS pointer.
    var pinSystemCursor: Bool
    private let cursorPinner: CursorPinning
    /// True in virtual-HID daemon mode: the daemon seizes the real guns,
    /// so they must not be opened here; the virtual devices (PIDs
    /// 0x6001/0x6002) provide the crosshairs instead.
    private var ignoreRealGunPIDs: Bool
    private let classifier: GunPlayerClassifier?
    private let clock: UptimeClock

    /// For devices that say neither what nor where they are.
    private var unknownDevices: UInt64 = 0

    /// - Parameter access: to `HIDDeviceMatch.genericDesktop`.
    init(access: HIDDeviceAccessing, permission: InputMonitoringPermission, axisPoller: AxisPolling, cursorPinner: CursorPinning,
         pinSystemCursor: Bool, ignoreRealGunPIDs: Bool, classifier: GunPlayerClassifier?, clock: UptimeClock) {
        self.access = access
        self.permission = permission
        self.axisPoller = axisPoller
        self.cursorPinner = cursorPinner
        self.pinSystemCursor = pinSystemCursor
        self.ignoreRealGunPIDs = ignoreRealGunPIDs
        self.classifier = classifier
        self.clock = clock
        access.onAttach = { [weak self] in self?.addDevice($0) }
        access.onDetach = { [weak self] in self?.removeDevice($0) }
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

    /// Owners must call `stop()` before releasing the tracker, so that its
    /// devices are closed.
    func start() {
        guard !access.isRunning else { return }
        // Without the permission macOS lists no devices and says nothing;
        // asking shows its prompt on the first run.
        permission.request()
        if let error = access.start() {
            NSLog("OmniEmu cursor manager open failed (%#x) — Input Monitoring may be denied", error.status)
        }
        axisPoller.start { [weak self] in self?.applyPolledSamples($0) }
    }

    func stop() {
        axisPoller.stop()
        access.stop()
        for record in devices.values { record.device.close() }
        devices.removeAll()
    }

    /// Switches between the real guns and the driver's virtual ones,
    /// looking at every connected device again.
    func setIgnoresRealGuns(_ ignores: Bool) {
        guard ignores != ignoreRealGunPIDs else { return }
        ignoreRealGunPIDs = ignores
        guard access.isRunning else { return }
        let removed = Array(devices.values)
        stop()
        removed.forEach(reportDetached)
        onCursorsChanged?()
        start()
    }

    private func reportDetached(_ record: DeviceRecord) {
        guard PointerAttachPolicy.isGun(pid: record.pid) else { return }
        onGunDetached?(GunDetachEvent(id: record.id, pid: record.pid,
                                      locationID: record.locationID))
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
    private func addDevice(_ device: HIDDevice) {
        let id = trackingID(of: device.info), pid = Int32(truncatingIfNeeded: device.info.productID)
        guard devices[id] == nil, passesInterfaceCheck(device.info), passesGunCheck(device.info, pid: pid) else { return }
        // The daemon writes player assignments into the shared store;
        // re-read when a virtual device attaches so its player is fresh.
        if GunModel.virtualGunMousePIDs.contains(pid) { classifier?.reload() }
        let name = device.info.name ?? "Pointer \(devices.count + 1)", elements = device.elements
        let layout = PointerDeviceClassifier.layout(of: elements)
        guard let record = makeRecord(device: device, id: id, name: name, pid: pid, elements: elements, layout: layout),
              open(record) else { return }
        register(record, x: layout.x.map { elements[$0.elementIndex] }, y: layout.y.map { elements[$0.elementIndex] })
    }

    /// The same for every interface of a composite device without a registry
    /// ID, as they share the place they are plugged in.
    private func trackingID(of info: HIDDeviceInfo) -> UInt64 {
        if let known = info.registryID ?? info.usbLocation { return known }
        unknownDevices += 1
        return UInt64.max - unknownDevices
    }

    /// Gamepads and second interfaces of an already tracked composite
    /// device never get a cursor.
    private func passesInterfaceCheck(_ info: HIDDeviceInfo) -> Bool {
        let rejection = PointerAttachPolicy.interfaceRejection(
            primaryUsage: info.primaryUsage ?? 0,
            locationID: info.usbLocation,
            trackedLocationIDs: devices.values.map(\.locationID)
        )
        switch rejection {
        case nil:
            return true
        case .duplicateInterface:
            NSLog("OmniEmu cursor skip (duplicate interface): %@", info.name ?? "Pointer")
            return false
        case .gamepad, .daemonSeizedGun, .virtualGunStick:
            return false
        }
    }

    /// Real guns the daemon owns and the virtual joysticks never get a
    /// cursor: one gun must not grow two crosshairs (the LocationID
    /// dedupe in `passesInterfaceCheck` is a second guard).
    private func passesGunCheck(_ info: HIDDeviceInfo, pid: Int32) -> Bool {
        switch PointerAttachPolicy.gunRejection(pid: pid, ignoreRealGunPIDs: ignoreRealGunPIDs) {
        case nil:
            return true
        case .daemonSeizedGun:
            NSLog("OmniEmu cursor skip (daemon-seized gun): %@", info.name ?? "gun")
            return false
        case .virtualGunStick, .gamepad, .duplicateInterface:
            return false
        }
    }

    /// Classifies the device's elements; nil for a device that gets no
    /// device cursor.
    private func makeRecord(device: HIDDevice, id: UInt64, name: String, pid: Int32,
                            elements: [HIDElementDescription], layout: PointerDeviceLayout) -> DeviceRecord? {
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
            xAxis: layout.x.map { PointerAxis($0, invertsRelativeDeltas: false) },
            yAxis: layout.y.map { PointerAxis($0, invertsRelativeDeltas: true) },
            elementCookies: Set(layout.routedElementIndices.map { elements[$0].cookie })
        )
        record.player = classifier?.player(forPID: pid)
        return record
    }

    /// Opens the device without seizing it; false (logged) on failure.
    private func open(_ record: DeviceRecord) -> Bool {
        do {
            try record.device.open { [weak self, weak record] value in
                if let record { self?.handle(value, of: record) }
            }
            return true
        } catch {
            NSLog("Cursor device open failed: %@", record.name)
            return false
        }
    }

    private func register(_ record: DeviceRecord, x: HIDElementDescription?, y: HIDElementDescription?) {
        devices[record.id] = record
        axisPoller.register(id: record.id, x: x.flatMap(record.device.reader), y: y.flatMap(record.device.reader))
        onCursorsChanged?()
        if PointerAttachPolicy.isGun(pid: record.pid) {
            onGunAttached?(GunAttachEvent(id: record.id, name: record.name, pid: record.pid,
                                          locationID: record.locationID,
                                          player: record.player))
        }
        NSLog("Cursor device attached: %@", record.name)
    }

    private func removeDevice(_ device: HIDDevice) {
        guard let record = devices.values.first(where: { $0.device === device }) else { return }
        devices.removeValue(forKey: record.id)
        // Stop polling before the device closes: unregister returns only
        // once no poll tick is reading this device, so a concurrent
        // GetValue cannot race the close.
        axisPoller.unregister(id: record.id)
        device.close()
        reportDetached(record)
        onCursorsChanged?()
        NSLog("Cursor device removed: %@", record.name)
    }

    // MARK: - Input handling

    /// Applies one batch of raw samples read by the axis poller. Runs on
    /// the main actor; the samples arrived off-main so no HID IPC happens
    /// here.
    private func applyPolledSamples(_ samples: [UInt64: (x: Int?, y: Int?)]) {
        guard !samples.isEmpty else { return }
        let now = clock.now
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

    private func handle(_ value: HIDInputValue, of record: DeviceRecord) {
        guard devices[record.id] === record else { return }
        let usage = value.element.usage
        let kind = PointerInputKind(usagePage: value.element.usagePage, usage: usage)
        // Only its mouse's axes, for example, not a second collection's.
        guard record.elementCookies.contains(value.element.cookie) else {
            // Keyboard usages lie outside the registered set and carry the
            // gun's player switch.
            if kind == .keyboard, value.value != 0 {
                classifyPlayerSwitch(usage: usage, of: record)
            }
            return
        }
        switch kind {
        case .axis(let axis):
            applyCallbackAxis(axis, raw: value.value, of: record)
        case .button(let number):
            applyButton(number, pressed: value.value != 0, at: value.uptime, of: record)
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
        record[axis: axis]?.apply(raw, time: clock.now)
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

extension HIDDeviceInfo {
    /// Where it is plugged in; nil when it does not say.
    var usbLocation: UInt64? { locationID == 0 ? nil : UInt64(truncatingIfNeeded: locationID) }
}
