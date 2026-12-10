import Foundation
import IOKit.hid

/// One IOHIDValue copied inside the device input callback. IOHIDValue is
/// only valid for the duration of the callback, so the callback snapshots
/// the fields it needs before hopping to the main actor.
public struct HIDValueSnapshot: Sendable {
    public let cookie: UInt32
    public let usagePage: UInt32
    public let usage: UInt32
    public let intValue: Int
    /// Element's logical range, so absolute axes can be normalized.
    public let logicalMin: Int
    public let logicalMax: Int

    public init(cookie: UInt32, usagePage: UInt32, usage: UInt32, intValue: Int, logicalMin: Int = 0, logicalMax: Int = 0) {
        self.cookie = cookie
        self.usagePage = usagePage
        self.usage = usage
        self.intValue = intValue
        self.logicalMin = logicalMin
        self.logicalMax = logicalMax
    }

    /// Value mapped onto 0...1 by the logical range; nil without a range.
    public var normalized: Double? {
        guard logicalMax > logicalMin else { return nil }
        return Double(intValue - logicalMin) / Double(logicalMax - logicalMin)
    }
}

/// Context box handed to a device's input callback. The C callback cannot
/// capture anything — not even a closure — so everything it needs (owner,
/// device, handler) travels in this box, passed as the callback context.
/// Kept alive by the owning `HIDDeviceSession`; the owner is weak because
/// the box outlives the callback registration window. Top-level (not
/// nested in the generic session) so the callback closure needs no
/// generic capture.
public final class HIDCallbackBox {
    public weak var owner: AnyObject?
    public let device: IOHIDDevice
    public let onValue: (AnyObject, HIDValueSnapshot) -> Void

    public init(owner: AnyObject, device: IOHIDDevice, onValue: @escaping (AnyObject, HIDValueSnapshot) -> Void) {
        self.owner = owner
        self.device = device
        self.onValue = onValue
    }
}

/// Owns one directly-opened HID device: open, runloop scheduling, input
/// callback registration and close. Manager-level input callbacks never
/// fire for devices opened directly, so every raw HID client registers its
/// own device-level callback; this type is the shared version of that
/// lifecycle. The C callback cannot capture context, so the owner travels
/// in an unretained box and is held weak — the box itself is kept alive
/// by the session, so the owner must `close()` before releasing it.
@MainActor
public final class HIDDeviceSession<Owner: AnyObject> {
    public let device: IOHIDDevice
    private var box: HIDCallbackBox?
    private(set) var isOpen = false

    /// - Parameters:
    ///   - owner: Receives value callbacks, held weakly.
    ///   - onValue: Delivered on the main actor after every input value.
    public init(device: IOHIDDevice, owner: Owner, onValue: @escaping (Owner, HIDValueSnapshot) -> Void) {
        self.device = device
        // Type-erase the handler so the box never mentions the generic
        // parameter.
        box = HIDCallbackBox(owner: owner, device: device) { anyOwner, snapshot in
            guard let owner = anyOwner as? Owner else { return }
            onValue(owner, snapshot)
        }
    }

    /// Opens the device, schedules it on the main run loop and registers
    /// the input value callback. Returns the open result; on failure the
    /// device stays untouched and the session can be retried with other
    /// options (e.g. seize first, non-exclusive fallback).
    @discardableResult
    public func open(options: IOOptionBits = IOOptionBits(kIOHIDOptionsTypeNone)) -> IOReturn {
        guard !isOpen else { return kIOReturnSuccess }
        let result = IOHIDDeviceOpen(device, options)
        guard result == kIOReturnSuccess else { return result }
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        guard let box else { return kIOReturnError }
        IOHIDDeviceRegisterInputValueCallback(device, { ctx, _, _, value in
            guard let ctx else { return }
            let box = Unmanaged<HIDCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
            guard let owner = box.owner else { return }
            // IOHIDValue is only valid for the duration of the callback, so
            // copy the fields before hopping to the main actor.
            let element = IOHIDValueGetElement(value)
            let snapshot = HIDValueSnapshot(
                cookie: IOHIDElementGetCookie(element),
                usagePage: IOHIDElementGetUsagePage(element),
                usage: IOHIDElementGetUsage(element),
                intValue: IOHIDValueGetIntegerValue(value),
                logicalMin: IOHIDElementGetLogicalMin(element),
                logicalMax: IOHIDElementGetLogicalMax(element)
            )
            Task { @MainActor in box.onValue(owner, snapshot) }
        }, Unmanaged.passUnretained(box).toOpaque())
        isOpen = true
        return result
    }

    /// Unregisters the callback, unschedules and closes the device. Safe
    /// to call on a session that was never opened.
    public func close() {
        guard isOpen else { return }
        IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        isOpen = false
    }
}

/// Property accessors and element predicates every raw HID client needs.
/// One shared implementation so cursor tracking, gamepad handling and the
/// calibrator never disagree about a device.
public enum IOHIDDeviceInfo {
    /// Stable per-interface identity. Composite devices can also expose a
    /// random RegistryEntryID, so callers that track composite devices
    /// should pass `locationFallback: true` to key on the USB location
    /// (stable across callbacks and interfaces) instead of a random value.
    public static func registryID(of device: IOHIDDevice, locationFallback: Bool = false) -> UInt64 {
        let prop = IOHIDDeviceGetProperty(device, "RegistryEntryID" as CFString)
        if let number = prop as? NSNumber { return number.uint64Value }
        if locationFallback, let location = locationID(of: device) { return location }
        return UInt64.random(in: 1...UInt64.max)
    }

    /// USB location of the physical device an HID interface belongs to.
    /// Identical for every interface of one composite device.
    public static func locationID(of device: IOHIDDevice) -> UInt64? {
        guard let number = IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber else {
            return nil
        }
        return number.uint64Value
    }

    public static func productName(of device: IOHIDDevice) -> String? {
        IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
    }

    public static func vendorID(of device: IOHIDDevice) -> Int {
        (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
    }

    public static func productID(of device: IOHIDDevice) -> Int32 {
        (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.int32Value ?? 0
    }

    public static func primaryUsage(of device: IOHIDDevice) -> Int {
        (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
    }

    public static func transport(of device: IOHIDDevice) -> String? {
        IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String
    }

    /// Absolute vs relative: relative devices (mice, trackpads) report
    /// deltas and their logical minimum is negative (-127...127); absolute
    /// devices (light guns, touchscreens) report positions with a
    /// non-negative minimum. RetroShooter-style guns use small absolute
    /// ranges (0...1023), so a pure range check misclassifies them — the
    /// minimum sign is the reliable discriminator.
    public static func isAbsolute(_ element: IOHIDElement) -> Bool {
        let min = Double(IOHIDElementGetLogicalMin(element))
        let max = Double(IOHIDElementGetLogicalMax(element))
        guard max > min, min >= 0 else { return false }
        return (max - min) > Self.absoluteRangeThreshold
    }

    /// Minimum logical range an element must span to count as absolute.
    public static let absoluteRangeThreshold: Double = 512
}
