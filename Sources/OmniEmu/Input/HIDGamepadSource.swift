import Foundation
import IOKit.hid
import GunCalibrationLib
import HIDAccess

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
        let device: HIDDevice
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

        init(device: HIDDevice, name: String, layout: GamepadElementLayout, elementCookies: Set<UInt32>) {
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

    /// Every device of the generic desktop page; `addDevice` keeps those with
    /// a hat switch or d-pad.
    private let access: HIDDeviceAccessing
    private var devices: [ObjectIdentifier: DeviceRecord] = [:]
    /// Skip the seized real guns in daemon mode (they already fail to
    /// open, but the log stays clean).
    var excludeRealGunPIDs = false

    /// Current combined d-pad direction across all attached gamepads.
    private(set) var dpad: (x: Int, y: Int) = (0, 0)

    /// Set once when a button transitions to pressed; consumed by
    /// `pollButtonPresses`.
    private var armedButtons: Set<Int> = []

    /// - Parameter access: to `HIDDeviceMatch.genericDesktop`.
    init(access: HIDDeviceAccessing) {
        self.access = access
        access.onAttach = { [weak self] in self?.addDevice($0) }
        access.onDetach = { [weak self] in self?.removeDevice($0) }
    }

    // MARK: - Lifecycle

    /// Owners must call `stop()` before releasing the source, so that its
    /// devices are closed.
    func start() {
        guard !access.isRunning else { return }
        let error = access.start()
        NSLog("OmniEmu hid gamepad start: manager open=%#x", error?.status ?? kIOReturnSuccess)
    }

    func stop() {
        access.stop()
        for record in devices.values { record.device.close() }
        devices.removeAll()
        dpad = (0, 0)
        armedButtons.removeAll()
    }

    // MARK: - Device attach/detach

    /// Attach pipeline: identity check, element classification, open,
    /// register. Each step logs its own outcome.
    private func addDevice(_ device: HIDDevice) {
        guard devices[device.id] == nil, shouldTrack(pid: Int32(truncatingIfNeeded: device.info.productID)),
              let record = makeRecord(of: device), open(record) else { return }
        devices[device.id] = record
        NSLog("OmniEmu hid gamepad attached: %@", record.name)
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
    private func makeRecord(of device: HIDDevice) -> DeviceRecord? {
        let info = device.info, elements = device.elements
        let layout = GamepadElementClassifier.layout(of: elements)
        let name = info.name ?? "?"
        NSLog("OmniEmu hid gamepad candidate: %@ vid=%#06x pid=%#06x transport=%@ elements=%d hat=%@ dpad=%d buttons=%d",
              name, info.vendorID, info.productID, info.transport ?? "?",
              elements.count, layout.hatIndex != nil ? "yes" : "no",
              layout.dpadIndices.count, layout.buttonIndices.count)

        // Pads the Game Controller framework manages deliver no usable
        // button reports to raw HID clients; MFiGamepadSource owns them.
        if Self.mfiManagedVendorIDs.contains(info.vendorID) {
            NSLog("OmniEmu hid gamepad skip (MFi-managed): %@", name)
            return nil
        }
        guard layout.isGamepad else { return nil }
        return DeviceRecord(device: device, name: name, layout: layout,
                            elementCookies: Set(layout.routedElementIndices.map { elements[$0].cookie }))
    }

    /// Seizes the device (falling back to a shared open for devices that
    /// refuse it) unless it is a cursor device, which both sources share;
    /// see `GamepadElementClassifier.shouldSeize`. False (logged) when no
    /// open succeeded.
    private func open(_ record: DeviceRecord) -> Bool {
        let device = record.device
        let onValue: @MainActor (HIDInputValue) -> Void = { [weak self, weak record] value in
            if let record { self?.handle(value, of: record) }
        }
        let shouldSeize = GamepadElementClassifier.shouldSeize(record.layout, primaryUsage: device.info.primaryUsage ?? 0)
        if shouldSeize, (try? device.open(exclusively: true, onValue: onValue)) != nil {
            NSLog("OmniEmu hid gamepad open ok (seize=yes): %@", record.name)
            return true
        }
        do {
            try device.open(onValue: onValue)
            NSLog("OmniEmu hid gamepad open ok (seize=no): %@", record.name)
            return true
        } catch {
            NSLog("OmniEmu hid gamepad open failed (%#x, seize %@): %@", error.status,
                  shouldSeize ? "failed" : "skipped for cursor device", record.name)
            return false
        }
    }

    private func removeDevice(_ device: HIDDevice) {
        guard let record = devices.removeValue(forKey: device.id) else { return }
        device.close()
        rebuildDpad()
        NSLog("OmniEmu hid gamepad removed: %@", record.name)
    }

    // MARK: - Input handling

    private func handle(_ value: HIDInputValue, of record: DeviceRecord) {
        guard devices[record.device.id] === record, record.elementCookies.contains(value.element.cookie) else { return }
        let usagePage = value.element.usagePage, usage = Int(value.element.usage), intValue = value.value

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
