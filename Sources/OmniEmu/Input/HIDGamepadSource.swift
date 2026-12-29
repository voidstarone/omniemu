import Foundation
import IOKit.hid
import GunCalibrationLib

/// Reads d-pad/hat-switch and face-button state from raw HID game
/// controllers (gamepads, arcade sticks, gun handles with d-pads). Devices
/// without a hat switch or d-pad usages are ignored, so pointer-only light
/// guns flow through MultiCursorController only.
///
/// Gun handles that also carry a hat switch are claimed for d-pad
/// navigation, but a device with absolute pointer axes is shared with
/// MultiCursorController instead of seized, and its primary trigger never
/// counts as a gamepad button.
///
/// Pads claimed by Apple's Game Controller framework (Sony, Microsoft,
/// Nintendo) are skipped here: the framework leaves them in a private
/// report mode where raw HID clients only see a motion-data stream, so
/// they are handled by MFiGamepadSource instead.
@MainActor
final class HIDGamepadSource: GamepadSource {
    private final class DeviceRecord {
        let device: IOHIDDevice
        let name: String
        /// Which elements are the hat, d-pad and buttons. A device with
        /// absolute pointer axes is a cursor device: opened
        /// non-exclusively, and its primary trigger (usage 1) is not a
        /// gamepad button.
        let layout: GamepadElementLayout
        /// Cookies of the routed elements. Cookies are unique per device,
        /// not globally, so routing is scoped to this record instead of a
        /// process-wide map (two identical pads share cookie values).
        let elementCookies: Set<UInt32>
        var hatValue: Int = -1
        var dpadPressed: Set<Int> = []
        var buttons: Set<Int> = []
        /// Owns the device's open/close and callback lifecycle.
        var session: HIDDeviceSession<HIDGamepadSource>?

        init(device: IOHIDDevice, name: String, layout: GamepadElementLayout, elementCookies: Set<UInt32>) {
            self.device = device
            self.name = name
            self.layout = layout
            self.elementCookies = elementCookies
        }

        var hasHat: Bool { layout.hatIndex != nil }
    }

    /// Hat-switch positions per HID spec: 0 up, clockwise to 7 up-left,
    /// -1 centered.
    private enum HatPosition {
        static let centered = -1
        static let up = 0
        static let upRight = 1
        static let right = 2
        static let downRight = 3
        static let down = 4
        static let downLeft = 5
        static let left = 6
        static let upLeft = 7
    }

    /// Vendor IDs managed by the Game Controller framework; raw HID access
    /// to these pads delivers no usable button reports on macOS.
    private static let mfiManagedVendorIDs: Set<Int> = [
        0x054C, // Sony
        0x045E, // Microsoft
        0x057E, // Nintendo
    ]

    /// Every Generic Desktop device; `addDevice` keeps the ones with a hat
    /// switch or d-pad. Lazy so the handlers can capture self after full
    /// initialization.
    private lazy var monitor = HIDDeviceMonitor(
        matching: [kIOHIDDeviceUsagePageKey: 0x01],
        onAttach: { [weak self] device in self?.addDevice(device) },
        onDetach: { [weak self] device in self?.removeDevice(device) }
    )
    private var devices: [UInt64: DeviceRecord] = [:]
    /// Skip the seized real guns in daemon mode (they already fail to
    /// open, but the log stays clean).
    var excludeRealGunPIDs = false

    /// Current combined d-pad direction across all attached gamepads.
    private(set) var dpad: (x: Int, y: Int) = (0, 0)

    /// Set once when a button transitions to pressed; consumed by
    /// `pollButtonPresses`.
    private var armedButtons: Set<Int> = []

    // MARK: - Lifecycle

    /// Owners must call `stop()` before releasing the source: the HID
    /// callbacks hold unretained contexts, and the device sessions must be
    /// closed while the source is still alive.
    func start() {
        guard !monitor.isRunning else { return }
        // A failed open is only logged: the monitor keeps running.
        let openResult = monitor.start()
        let matched = monitor.matchedDevices()
        NSLog("OmniEmu hid gamepad start: manager open=%#x matched=%d%@", openResult, matched.count,
              matched.map { " [" + (IOHIDDeviceInfo.productName(of: $0) ?? "?") + "]" }.joined())
    }

    func stop() {
        monitor.stop()
        // Devices were opened (and possibly seized) directly, so the manager
        // does not close them for us.
        for record in devices.values {
            closeDevice(record)
        }
        devices.removeAll()
        dpad = (0, 0)
        armedButtons.removeAll()
    }

    // MARK: - Device attach/detach

    /// Attach pipeline: identity check, element classification, open,
    /// register. Each step logs its own outcome.
    private func addDevice(_ device: IOHIDDevice) {
        let id = IOHIDDeviceInfo.registryID(of: device)
        guard devices[id] == nil, shouldTrack(pid: IOHIDDeviceInfo.productID(of: device)) else { return }
        guard let elements = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] else {
            return
        }
        guard let record = parseElements(elements, of: device), openSession(for: record) else { return }
        register(record, id: id)
    }

    /// Virtual gun devices (OmniEmuGunHID dext) must never be claimed as
    /// navigation pads: seizing the virtual joysticks would starve the
    /// emulators' SDL. Real guns join the exclusion in daemon mode so
    /// their failed open does not spam the log.
    private func shouldTrack(pid: Int32) -> Bool {
        !(GunModel.virtualPIDs.contains(pid) || (excludeRealGunPIDs && GunModel.seizedPIDs.contains(pid)))
    }

    /// Classifies the device's elements and logs the candidate; nil for an
    /// MFi-managed pad or a device without hat switch or d-pad.
    private func parseElements(_ elements: [IOHIDElement], of device: IOHIDDevice) -> DeviceRecord? {
        let descriptions = elements.map { HIDElementDescription($0) }
        let layout = GamepadElementClassifier.layout(of: descriptions)
        let name = IOHIDDeviceInfo.productName(of: device) ?? "?"
        NSLog("OmniEmu hid gamepad candidate: %@ vid=%#06x pid=%#06x transport=%@ elements=%d hat=%@ dpad=%d buttons=%d",
              name, IOHIDDeviceInfo.vendorID(of: device), IOHIDDeviceInfo.productID(of: device), IOHIDDeviceInfo.transport(of: device) ?? "?",
              elements.count, layout.hatIndex != nil ? "yes" : "no",
              layout.dpadIndices.count, layout.buttonIndices.count)

        // Pads the Game Controller framework manages deliver no usable
        // button reports to raw HID clients; MFiGamepadSource owns them.
        if Self.mfiManagedVendorIDs.contains(IOHIDDeviceInfo.vendorID(of: device)) {
            NSLog("OmniEmu hid gamepad skip (MFi-managed): %@", name)
            return nil
        }
        guard layout.isGamepad else { return nil }
        return DeviceRecord(device: device, name: name, layout: layout,
                            elementCookies: Set(layout.routedElementIndices.map { descriptions[$0].cookie }))
    }

    /// Seizes the device (falling back to a shared open for devices that
    /// refuse it) unless it is a cursor device, which both sources share;
    /// see `GamepadElementClassifier.shouldSeize`. False (logged) when no
    /// open succeeded.
    private func openSession(for record: DeviceRecord) -> Bool {
        let device = record.device
        let session = HIDDeviceSession(device: device, owner: self) { owner, snapshot in
            owner.handleValue(device: device, snapshot: snapshot)
        }
        let shouldSeize = GamepadElementClassifier.shouldSeize(
            record.layout, primaryUsage: IOHIDDeviceInfo.primaryUsage(of: device))
        var openResult = kIOReturnError
        let seized: Bool
        if shouldSeize {
            openResult = session.open(options: IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
            seized = openResult == kIOReturnSuccess
            if !seized {
                openResult = session.open()
            }
        } else {
            openResult = session.open()
            seized = false
        }
        guard openResult == kIOReturnSuccess else {
            // Only the shared open can have failed last: either the seize
            // was tried and refused first, or it was skipped on purpose.
            NSLog("OmniEmu hid gamepad open failed (%#x, seize %@): %@", openResult,
                  shouldSeize ? "failed" : "skipped for cursor device", record.name)
            return false
        }
        NSLog("OmniEmu hid gamepad open ok (seize=%@): %@", seized ? "yes" : "no", record.name)
        record.session = session
        return true
    }

    private func register(_ record: DeviceRecord, id: UInt64) {
        devices[id] = record
        NSLog("OmniEmu hid gamepad attached: %@", record.name)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        // Look the record up by device identity: re-deriving the registry
        // id can hit the random fallback, miss the map, and leave the pad
        // open and seized forever.
        guard let id = devices.first(where: { $0.value.device === device })?.key,
              let record = devices.removeValue(forKey: id) else { return }
        closeDevice(record)
        rebuildDpad()
        NSLog("OmniEmu hid gamepad removed: %@", IOHIDDeviceInfo.productName(of: device) ?? "?")
    }

    private func closeDevice(_ record: DeviceRecord) {
        record.session?.close()
        record.session = nil
    }

    // MARK: - Input handling

    private func handleValue(device: IOHIDDevice, snapshot: HIDValueSnapshot) {
        let cookie = snapshot.cookie
        let usagePage = snapshot.usagePage
        let usage = Int(snapshot.usage)
        let intValue = snapshot.intValue
        // Two identical guns share every element cookie value; route by the
        // device this callback was registered on, then confirm the element
        // belongs to this record's registered set.
        guard let record = devices.values.first(where: { $0.device === device }),
              record.elementCookies.contains(cookie) else { return }

        if usagePage == 0x01, usage == 0x39 {
            record.hatValue = intValue
        } else if usagePage == 0x01, (0x90...0x93).contains(usage) {
            if intValue != 0 {
                record.dpadPressed.insert(usage)
            } else {
                record.dpadPressed.remove(usage)
            }
        } else if usagePage == 0x09, (1...16).contains(usage) {
            let pressed = intValue != 0
            let wasPressed = record.buttons.contains(usage)
            if pressed {
                if !wasPressed { armedButtons.insert(usage) }
                record.buttons.insert(usage)
            } else {
                record.buttons.remove(usage)
            }
        }
        rebuildDpad()
    }

    private func rebuildDpad() {
        var x = 0
        var y = 0
        for record in devices.values {
            if record.hasHat {
                switch record.hatValue {
                case HatPosition.upRight, HatPosition.right, HatPosition.downRight: x += 1
                case HatPosition.downLeft, HatPosition.left, HatPosition.upLeft: x -= 1
                default: break
                }
                switch record.hatValue {
                case HatPosition.up, HatPosition.upRight, HatPosition.upLeft: y += 1
                case HatPosition.downRight, HatPosition.down, HatPosition.downLeft: y -= 1
                default: break
                }
            }
            if record.dpadPressed.contains(0x93) { x += 1 }
            if record.dpadPressed.contains(0x92) { x -= 1 }
            if record.dpadPressed.contains(0x90) { y += 1 }
            if record.dpadPressed.contains(0x91) { y -= 1 }
        }
        x = Swift.min(Swift.max(x, -1), 1)
        y = Swift.min(Swift.max(y, -1), 1)
        dpad = (x, y)
    }

    /// Returns button numbers that were pressed since the last poll.
    func pollButtonPresses() -> Set<Int> {
        let pressed = armedButtons
        armedButtons.removeAll()
        return pressed
    }
}
