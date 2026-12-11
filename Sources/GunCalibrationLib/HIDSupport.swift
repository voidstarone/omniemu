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
    /// When the device reported the value, in seconds of system uptime
    /// (the clock `ProcessInfo.systemUptime` and `NSEvent.timestamp` use),
    /// so consumers can order it against other input however late the
    /// main actor gets to it.
    public let uptime: TimeInterval

    public init(
        cookie: UInt32, usagePage: UInt32, usage: UInt32, intValue: Int,
        logicalMin: Int = 0, logicalMax: Int = 0,
        uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        self.cookie = cookie
        self.usagePage = usagePage
        self.usage = usage
        self.intValue = intValue
        self.logicalMin = logicalMin
        self.logicalMax = logicalMax
        self.uptime = uptime
    }

    /// Converts an IOHIDValue timestamp (mach absolute time) to seconds of
    /// system uptime.
    public static func uptime(fromMachTime machTime: UInt64) -> TimeInterval {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let nanoseconds = Double(machTime) * Double(timebase.numer) / Double(timebase.denom)
        return nanoseconds / 1_000_000_000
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
    private let box: HIDCallbackBox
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
                logicalMax: IOHIDElementGetLogicalMax(element),
                uptime: HIDValueSnapshot.uptime(fromMachTime: IOHIDValueGetTimeStamp(value))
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

/// Owns one IOHIDManager: create, set matching, register the attach and
/// detach callbacks, schedule on the main run loop, open — and the mirror
/// image on `stop()`. Every raw HID client used to paste this sequence;
/// what differed between them is now explicit:
///
/// - `requestsListenAccess`: ask for the Input Monitoring permission
///   before creating the manager, so macOS prompts on first run.
/// - `openFailurePolicy`: whether a failed `IOHIDManagerOpen` leaves the
///   monitor running (matching callbacks may still fire) or abandons it.
///
/// The manager is opened without seizing; devices are opened (and
/// possibly seized) one by one through `HIDDeviceSession`, so closing the
/// manager never closes them.
///
/// The C callbacks carry an unretained pointer to the monitor, so the
/// owner must call `stop()` before releasing it. Handlers run on the main
/// actor and should capture their owner weakly.
@MainActor
public final class HIDDeviceMonitor {
    /// What `start()` does when `IOHIDManagerOpen` fails.
    public enum OpenFailurePolicy: Sendable {
        /// Keep the manager scheduled and the monitor running; the caller
        /// only reports the failure.
        case keepRunning
        /// Drop the manager again: the monitor is not running afterwards
        /// and `start()` may be retried.
        case abandon
    }

    private let matching: [String: Any]
    private let requestsListenAccess: Bool
    private let openFailurePolicy: OpenFailurePolicy
    private let onAttach: @MainActor (IOHIDDevice) -> Void
    private let onDetach: @MainActor (IOHIDDevice) -> Void
    private var manager: IOHIDManager?

    /// - Parameters:
    ///   - matching: The IOKit matching dictionary, passed through as is.
    ///   - requestsListenAccess: Request Input Monitoring access first.
    ///   - openFailurePolicy: See `OpenFailurePolicy`.
    ///   - onAttach: A matching device appeared (also fired for devices
    ///     already attached when the monitor starts).
    ///   - onDetach: A matching device went away.
    public init(matching: [String: Any],
                requestsListenAccess: Bool = false,
                openFailurePolicy: OpenFailurePolicy = .keepRunning,
                onAttach: @escaping @MainActor (IOHIDDevice) -> Void,
                onDetach: @escaping @MainActor (IOHIDDevice) -> Void) {
        self.matching = matching
        self.requestsListenAccess = requestsListenAccess
        self.openFailurePolicy = openFailurePolicy
        self.onAttach = onAttach
        self.onDetach = onDetach
    }

    /// True between a `start()` that kept the manager and `stop()`.
    public var isRunning: Bool { manager != nil }

    /// Starts matching and returns the `IOHIDManagerOpen` result. A
    /// monitor that is already running is left alone and reports success.
    @discardableResult
    public func start() -> IOReturn {
        guard manager == nil else { return kIOReturnSuccess }
        if requestsListenAccess {
            // HID device access is gated by the Input Monitoring privacy
            // setting (kTCCServiceListenEvent). Without approval the
            // manager silently matches nothing; requesting makes macOS
            // show the prompt on first run instead of failing silently.
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, matching as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let monitor = Unmanaged<HIDDeviceMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in monitor.deviceAttached(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let monitor = Unmanaged<HIDDeviceMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in monitor.deviceDetached(device) }
        }, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess, openFailurePolicy == .abandon {
            // Drop the unretained context before letting the manager go,
            // so no callback can ever reach a released monitor.
            IOHIDManagerRegisterDeviceMatchingCallback(mgr, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(mgr, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            return result
        }
        manager = mgr
        return result
    }

    /// Unregisters the callbacks and closes the manager. Devices opened
    /// through `HIDDeviceSession` stay open: the owner closes those. Safe
    /// to call on a monitor that is not running.
    public func stop() {
        guard let manager else { return }
        // Drop the unretained context before closing so a callback can
        // never fire against a deallocated monitor.
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
    }

    /// Devices the manager currently matches; empty when not running.
    public func matchedDevices() -> Set<IOHIDDevice> {
        guard let manager else { return [] }
        return (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
    }

    /// Attach hops that were queued before `stop()` are dropped here, so
    /// no client opens a device after it stopped.
    private func deviceAttached(_ device: IOHIDDevice) {
        guard manager != nil else { return }
        onAttach(device)
    }

    /// Detach is forwarded even when stopped: clients look the device up
    /// in their own registry, which `stop()` already emptied.
    private func deviceDetached(_ device: IOHIDDevice) {
        onDetach(device)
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
    /// non-negative minimum. An element counts as absolute when its
    /// minimum is non-negative AND its range exceeds
    /// `absoluteRangeThreshold`, which RetroShooter-style guns (0...1023)
    /// clear while small non-negative controls do not.
    public static func isAbsolute(_ element: IOHIDElement) -> Bool {
        isAbsolute(logicalMin: IOHIDElementGetLogicalMin(element),
                   logicalMax: IOHIDElementGetLogicalMax(element))
    }

    /// The same rule on plain numbers, so callers that already hold an
    /// element's logical range (and tests) need no IOHIDElement.
    public static func isAbsolute(logicalMin: Int, logicalMax: Int) -> Bool {
        let min = Double(logicalMin)
        let max = Double(logicalMax)
        guard max > min, min >= 0 else { return false }
        return (max - min) > Self.absoluteRangeThreshold
    }

    /// Minimum logical range an element must span to count as absolute.
    public static let absoluteRangeThreshold: Double = 512
}
