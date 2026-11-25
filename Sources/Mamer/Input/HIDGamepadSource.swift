import Foundation
import IOKit.hid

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
        var hatElement: IOHIDElement?
        /// Generic Desktop d-pad usages: up/down/left/right = 0x90...0x93.
        var dpadElements: [Int: IOHIDElement] = [:]
        /// Button page (0x09) usages 1...16, keyed by usage number.
        var buttonElements: [Int: IOHIDElement] = [:]
        /// True when the device carries absolute pointer axes, marking it as
        /// a cursor device MultiCursorController tracks. Such devices are
        /// opened non-exclusively and their primary trigger (usage 1) is
        /// not a gamepad button.
        var hasAbsolutePointerAxes = false
        var hatValue: Int = -1
        var dpadPressed: Set<Int> = []
        var buttons: Set<Int> = []
        /// Cookies of the elements registered above. Cookies are unique per
        /// device, not globally, so routing is scoped to this record instead
        /// of a process-wide map (two identical pads share cookie values).
        var elementCookies: Set<UInt32> = []
        /// Context box handed to the device's input callback; kept alive by
        /// the record so the callback can always resolve source and device.
        var callbackBox: InputCallbackBox?

        init(device: IOHIDDevice) {
            self.device = device
        }
    }

    /// The device-level input callback is a C function pointer, so it
    /// cannot capture context; everything it needs travels in this box
    /// passed as the callback context. The source is weak because the box
    /// outlives the callback registration window.
    private final class InputCallbackBox {
        weak var source: HIDGamepadSource?
        let device: IOHIDDevice

        init(source: HIDGamepadSource, device: IOHIDDevice) {
            self.source = source
            self.device = device
        }
    }

    /// Vendor IDs managed by the Game Controller framework; raw HID access
    /// to these pads delivers no usable button reports on macOS.
    private static let mfiManagedVendorIDs: Set<Int> = [
        0x054C, // Sony
        0x045E, // Microsoft
        0x057E, // Nintendo
    ]

    private var manager: IOHIDManager?
    private var devices: [UInt64: DeviceRecord] = [:]
    /// Skip the seized real guns in daemon mode (they already fail to
    /// open, but the log stays clean).
    var excludeRealGunPIDs = false

    /// Current combined d-pad direction across all attached gamepads.
    private(set) var dpad: (x: Int, y: Int) = (0, 0)

    /// Set once when a button transitions to pressed; consumed by
    /// `pollButtonPresses`.
    private var armedButtons: Set<Int> = []
    private(set) var isAttached = false

    // MARK: - Lifecycle

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [kIOHIDDeviceUsagePageKey: 0x01]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()

        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let source = Unmanaged<HIDGamepadSource>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in source.addDevice(device) }
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let source = Unmanaged<HIDGamepadSource>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in source.removeDevice(device) }
        }, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        let matched = (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? []
        NSLog("Mamer hid gamepad start: manager open=%#x matched=%d%@", openResult, matched.count,
              matched.map { " [" + (Self.productName(of: $0) ?? "?") + "]" }.joined())
        manager = mgr
    }

    func stop() {
        if let manager {
            // Drop the unretained context before closing so a callback can
            // never fire against a deallocated source.
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        // Devices were opened (and possibly seized) directly, so the manager
        // does not close them for us.
        for record in devices.values {
            closeDevice(record)
        }
        manager = nil
        devices.removeAll()
        dpad = (0, 0)
        armedButtons.removeAll()
        isAttached = false
    }

    deinit {
        // The IOHID callbacks hold an unretained context, so they must be
        // torn down before this instance goes away. Sources are owned by
        // main-actor controllers and released on the main thread.
        MainActor.assumeIsolated { stop() }
    }

    // MARK: - Device attach/detach

    private func addDevice(_ device: IOHIDDevice) {
        guard manager != nil else { return }
        let id = Self.registryID(of: device)
        guard devices[id] == nil else { return }
        let pid = Self.productID(of: device)
        // Virtual gun devices (MamerGunHID dext) must never be claimed as
        // navigation pads: seizing the virtual joysticks would starve the
        // emulators' SDL. Real guns join the exclusion in daemon mode so
        // their failed open does not spam the log.
        if Self.isVirtualGunPID(pid) || (excludeRealGunPIDs && MultiCursorController.isRealGunPID(Int32(pid))) {
            return
        }
        guard let elements = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] else {
            return
        }

        let record = DeviceRecord(device: device)
        var buttonCandidates: [(usage: Int, element: IOHIDElement)] = []
        for element in elements {
            let usagePage = IOHIDElementGetUsagePage(element)
            let usage = Int(IOHIDElementGetUsage(element))
            if usagePage == 0x01, usage == 0x39, record.hatElement == nil {
                record.hatElement = element
            } else if usagePage == 0x01, (0x90...0x93).contains(usage) {
                record.dpadElements[usage] = element
            } else if usagePage == 0x01, (usage == 0x30 || usage == 0x31) {
                if Self.isAbsolute(element) {
                    record.hasAbsolutePointerAxes = true
                }
            } else if usagePage == 0x09, (1...16).contains(usage) {
                buttonCandidates.append((usage, element))
            }
        }
        // The primary trigger of a cursor device fires through
        // MultiCursorController; counting it here would map one gun pull to
        // both A (launch selected) and the gun trigger (launch aimed-at
        // game). Decided after the axis scan so descriptor ordering cannot
        // matter.
        for candidate in buttonCandidates where !(record.hasAbsolutePointerAxes && candidate.usage == 1) {
            record.buttonElements[candidate.usage] = candidate.element
        }

        let name = Self.productName(of: device) ?? "?"
        NSLog("Mamer hid gamepad candidate: %@ vid=%#06x pid=%#06x transport=%@ elements=%d hat=%@ dpad=%d buttons=%d",
              name, Self.vendorID(of: device), Self.productID(of: device), Self.transport(of: device) ?? "?",
              elements.count, record.hatElement != nil ? "yes" : "no",
              record.dpadElements.count, record.buttonElements.count)

        // Pads the Game Controller framework manages deliver no usable
        // button reports to raw HID clients; MFiGamepadSource owns them.
        if Self.mfiManagedVendorIDs.contains(Self.vendorID(of: device)) {
            NSLog("Mamer hid gamepad skip (MFi-managed): %@", name)
            return
        }

        // Only devices with a d-pad or hat switch are gamepads; this keeps
        // light guns (buttons only) out of gamepad handling.
        guard record.hatElement != nil || !record.dpadElements.isEmpty else { return }

        // Sony pads in particular are claimed by Apple's Game Controller
        // framework, so a plain open fails with kIOReturnExclusiveAccess
        // and no input ever arrives. Seize the device; fall back to a
        // non-exclusive open for devices that refuse it.
        // Cursor devices (absolute-pointer guns, primary usage mouse or
        // pointer) are an exception: MultiCursorController tracks them for
        // aiming, and a seize would starve its input stream. Both sources
        // share the device non-exclusively.
        let primaryUsage = Self.primaryUsage(of: device)
        let cursorDevice = record.hasAbsolutePointerAxes && (primaryUsage == 1 || primaryUsage == 2)
        var openResult = kIOReturnError
        let seized: Bool
        if cursorDevice {
            openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            seized = false
        } else {
            openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
            seized = openResult == kIOReturnSuccess
            if !seized {
                openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            }
        }
        guard openResult == kIOReturnSuccess else {
            NSLog("Mamer hid gamepad open failed (%#x, seize %@): %@", openResult, seized ? "ok" : "failed", name)
            return
        }
        NSLog("Mamer hid gamepad open ok (seize=%@): %@", seized ? "yes" : "no", name)

        // Input callbacks must be registered on the device itself: the
        // device is opened directly, so manager-level input callbacks never
        // fire for it. Schedule it on the main run loop first.
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        // Two identical guns share every element cookie value; the box
        // carries this device into the callback so routing never bleeds one
        // gun's input into the other's record.
        let box = InputCallbackBox(source: self, device: device)
        record.callbackBox = box
        IOHIDDeviceRegisterInputValueCallback(device, { ctx, _, _, value in
            guard let ctx else { return }
            let box = Unmanaged<InputCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
            guard let source = box.source else { return }
            // IOHIDValue is only valid for the duration of the callback, so
            // copy the fields before hopping to the main actor.
            let element = IOHIDValueGetElement(value)
            let cookie = IOHIDElementGetCookie(element)
            let usagePage = IOHIDElementGetUsagePage(element)
            let usage = Int(IOHIDElementGetUsage(element))
            let intValue = IOHIDValueGetIntegerValue(value)
            Task { @MainActor in
                source.handleValue(
                    device: box.device,
                    cookie: cookie, usagePage: usagePage, usage: usage, intValue: intValue
                )
            }
        }, Unmanaged.passUnretained(box).toOpaque())

        devices[id] = record
        if let hat = record.hatElement { record.elementCookies.insert(IOHIDElementGetCookie(hat)) }
        for element in record.dpadElements.values { record.elementCookies.insert(IOHIDElementGetCookie(element)) }
        for element in record.buttonElements.values { record.elementCookies.insert(IOHIDElementGetCookie(element)) }

        isAttached = true
        NSLog("Mamer hid gamepad attached: %@", name)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        // Look the record up by device identity: re-deriving the registry
        // id can hit the random fallback, miss the map, and leave the pad
        // open and seized forever.
        guard let id = devices.first(where: { $0.value.device === device })?.key,
              let record = devices.removeValue(forKey: id) else { return }
        closeDevice(record)
        rebuildDpad()
        isAttached = !devices.isEmpty
        NSLog("Mamer hid gamepad removed: %@", Self.productName(of: device) ?? "?")
    }

    private func closeDevice(_ record: DeviceRecord) {
        IOHIDDeviceRegisterInputValueCallback(record.device, nil, nil)
        record.callbackBox = nil
        IOHIDDeviceUnscheduleFromRunLoop(record.device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(record.device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    // MARK: - Input handling

    private func handleValue(device: IOHIDDevice, cookie: UInt32, usagePage: UInt32, usage: Int, intValue: Int) {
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
            if record.hatElement != nil {
                // Hat positions: 0 up, clockwise to 7 up-left, -1 centered.
                switch record.hatValue {
                case 1, 2, 3: x += 1
                case 5, 6, 7: x -= 1
                default: break
                }
                switch record.hatValue {
                case 0, 1, 7: y += 1
                case 3, 4, 5: y -= 1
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

    // MARK: - IOKit helpers

    /// Absolute vs relative: relative devices (mice, trackpads) report
    /// deltas and their logical minimum is negative (-127...127); absolute
    /// devices (light guns, touchscreens) report positions with a
    /// non-negative minimum. RetroShooter-style guns use small absolute
    /// ranges (0...1023), so a pure range check misclassifies them — the
    /// minimum sign is the reliable discriminator. Mirrors
    /// MultiCursorController's classification so the two sources never
    /// disagree about a device.
    private static func isAbsolute(_ element: IOHIDElement) -> Bool {
        let min = Double(IOHIDElementGetLogicalMin(element))
        let max = Double(IOHIDElementGetLogicalMax(element))
        guard max > min, min >= 0 else { return false }
        return (max - min) > 512
    }

    private static func primaryUsage(of device: IOHIDDevice) -> Int {
        (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
    }

    private static func registryID(of device: IOHIDDevice) -> UInt64 {
        let prop = IOHIDDeviceGetProperty(device, "RegistryEntryID" as CFString)
        guard let number = prop as? NSNumber else { return UInt64.random(in: 1...UInt64.max) }
        return number.uint64Value
    }

    private static func productName(of device: IOHIDDevice) -> String? {
        IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
    }

    private static func vendorID(of device: IOHIDDevice) -> Int {
        (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
    }

    private static func productID(of device: IOHIDDevice) -> Int {
        (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
    }

    /// Virtual devices published by the MamerGunHID dext.
    static func isVirtualGunPID(_ pid: Int) -> Bool {
        pid == 0x6001 || pid == 0x6002 || pid == 0x6011 || pid == 0x6012
    }

    private static func transport(of device: IOHIDDevice) -> String? {
        IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String
    }
}
