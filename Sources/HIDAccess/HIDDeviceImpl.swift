import Foundation
import IOKit.hid

// The Mac's own input devices. These only pass on what IOKit says.

@MainActor
public final class HIDDeviceAccessImpl: HIDDeviceAccessing {
    public var onAttach: ((HIDDevice) -> Void)?
    public var onDetach: ((HIDDevice) -> Void)?

    private let matches: [HIDDeviceMatch]
    private let runLoop: CFRunLoop
    private let opensAll: Bool
    private let delivery: HIDDelivery
    private var manager: IOHIDManager?
    private var known: [IOHIDDevice: HIDDeviceImpl] = [:]

    /// - Parameters:
    ///   - runLoop: the main one, on which it reports.
    ///   - opensAll: opens every match as soon as it comes, not only those
    ///     someone reads.
    public init(matching matches: [HIDDeviceMatch], on runLoop: CFRunLoop, opensAll: Bool, delivery: HIDDelivery) {
        self.matches = matches
        self.runLoop = runLoop
        self.opensAll = opensAll
        self.delivery = delivery
    }

    public var isRunning: Bool { manager != nil }
    public var devices: [HIDDevice] { manager?.connected.map(device) ?? [] }

    public func start() -> HIDOpenError? {
        guard manager == nil else { return nil }
        let manager = IOHIDManager.make(matching: matches)
        self.manager = manager
        // `stop` ends the callbacks before this goes.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            HIDDeviceAccessImpl.with(context, device) { $0.came($1) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            HIDDeviceAccessImpl.with(context, device) { $0.went($1) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, runLoop, CFRunLoopMode.commonModes.rawValue)
        guard opensAll else { return nil }
        let status = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        return status == kIOReturnSuccess ? nil : HIDOpenError(status: status)
    }

    public func stop() {
        guard let manager else { return }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        if opensAll {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        } else {
            IOHIDManagerUnscheduleFromRunLoop(manager, runLoop, CFRunLoopMode.commonModes.rawValue)
        }
        self.manager = nil
        known = [:]
    }

    private func device(_ device: IOHIDDevice) -> HIDDevice {
        if let known = known[device] { return known }
        let new = HIDDeviceImpl(device, runLoop: runLoop, delivery: delivery)
        known[device] = new
        return new
    }

    private func came(_ raw: IOHIDDevice) {
        let device = device(raw)
        deliver { $0.onAttach?(device) }
    }

    private func went(_ raw: IOHIDDevice) {
        guard let device = known.removeValue(forKey: raw) else { return }
        deliver { $0.onDetach?(device) }
    }

    /// Nothing that waits is passed on once stopped.
    private func deliver(_ work: @escaping @MainActor (HIDDeviceAccessImpl) -> Void) {
        switch delivery {
        case .immediately:
            work(self)
        case .afterwards:
            let started = manager
            Task { [weak self] in
                guard let self, let manager = self.manager, manager === started else { return }
                work(self)
            }
        }
    }

    /// Callbacks arrive on the main run loop.
    private nonisolated static func with(
        _ context: UnsafeMutableRawPointer?, _ device: IOHIDDevice, _ work: @MainActor (HIDDeviceAccessImpl, IOHIDDevice) -> Void
    ) {
        guard let context else { return }
        let access = Unmanaged<HIDDeviceAccessImpl>.fromOpaque(context).takeUnretainedValue()
        nonisolated(unsafe) let device = device
        MainActor.assumeIsolated { work(access, device) }
    }
}

@MainActor
final class HIDDeviceImpl: HIDDevice {
    let info: HIDDeviceInfo
    let output: HIDOutputSending

    private let device: IOHIDDevice
    private let runLoop: CFRunLoop
    private let delivery: HIDDelivery
    private var listener: Listener?
    private lazy var controls = (IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement]) ?? []

    /// Longer than the reports of any pad.
    private static let shortestBuffer = 512

    init(_ device: IOHIDDevice, runLoop: CFRunLoop, delivery: HIDDelivery) {
        self.device = device
        self.runLoop = runLoop
        self.delivery = delivery
        info = HIDDeviceInfo(device)
        output = Output(device: device)
    }

    var elements: [HIDElementDescription] { controls.map(HIDElementDescription.init) }

    func open(exclusively: Bool, onValue: @escaping @MainActor (HIDInputValue) -> Void) throws(HIDOpenError) {
        guard listener == nil else { return }
        try open(options: exclusively ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone)
        let listener = Listener(delivery: delivery, onValue: onValue)
        self.listener = listener
        IOHIDDeviceRegisterInputValueCallback(device, { context, _, _, value in
            // Only valid during the callback, so it is copied here.
            guard let context, let value = HIDInputValue(value) else { return }
            Listener.with(context) { $0.take(value) }
        }, Unmanaged.passUnretained(listener).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.commonModes.rawValue)
    }

    func openForReports(_ onReport: @escaping @MainActor ([UInt8]) -> Void) throws(HIDOpenError) {
        guard listener == nil else { return }
        try open(options: kIOHIDOptionsTypeNone)
        let longest = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0
        let listener = Listener(delivery: delivery, bufferSize: max(longest, Self.shortestBuffer), onReport: onReport)
        self.listener = listener
        IOHIDDeviceRegisterInputReportCallback(device, listener.buffer.baseAddress!, listener.buffer.count, { context, _, _, _, _, report, length in
            guard let context else { return }
            // IOKit writes the next one over it.
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            Listener.with(context) { $0.take(bytes) }
        }, Unmanaged.passUnretained(listener).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.commonModes.rawValue)
    }

    private func open(options: Int) throws(HIDOpenError) {
        let status = IOHIDDeviceOpen(device, IOOptionBits(options))
        guard status == kIOReturnSuccess else { throw HIDOpenError(status: status) }
    }

    func close() {
        guard let listener else { return }
        if listener.buffer.isEmpty {
            IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
        } else {
            IOHIDDeviceRegisterInputReportCallback(device, listener.buffer.baseAddress!, listener.buffer.count, nil, nil)
        }
        IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        listener.isClosed = true
        self.listener = nil
    }

    func currentValues(of elements: [HIDElementDescription]) -> [HIDInputValue] {
        elements.compactMap { element in
            // Without a time it has not been reported yet.
            guard let value = reading(element)?.current(), IOHIDValueGetTimeStamp(value) != 0 else { return nil }
            return HIDInputValue(value)
        }
    }

    func reader(of element: HIDElementDescription) -> HIDElementReading? { reading(element) }

    private func reading(_ element: HIDElementDescription) -> Reader? {
        controls.first { IOHIDElementGetCookie($0) == element.cookie }.map { Reader(device: device, element: $0) }
    }

    /// What the callbacks point to. The device keeps it until it is closed.
    private final class Listener {
        let buffer: UnsafeMutableBufferPointer<UInt8>
        @MainActor var isClosed = false
        private let delivery: HIDDelivery
        private let onValue: @MainActor (HIDInputValue) -> Void
        private let onReport: @MainActor ([UInt8]) -> Void

        init(
            delivery: HIDDelivery, bufferSize: Int = 0,
            onValue: @escaping @MainActor (HIDInputValue) -> Void = { _ in }, onReport: @escaping @MainActor ([UInt8]) -> Void = { _ in }
        ) {
            self.delivery = delivery
            self.onValue = onValue
            self.onReport = onReport
            buffer = .allocate(capacity: bufferSize)
        }

        deinit { buffer.deallocate() }

        @MainActor func take(_ value: HIDInputValue) { deliver { $0.onValue(value) } }
        @MainActor func take(_ report: [UInt8]) { deliver { $0.onReport(report) } }

        @MainActor private func deliver(_ work: @escaping @MainActor (Listener) -> Void) {
            switch delivery {
            case .immediately: work(self)
            case .afterwards: Task { @MainActor in if !isClosed { work(self) } }
            }
        }

        /// Callbacks arrive on the main run loop.
        static func with(_ context: UnsafeMutableRawPointer, _ work: @MainActor (Listener) -> Void) {
            nonisolated(unsafe) let listener = Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { work(listener) }
        }
    }

    /// IOKit's calls for both lock by themselves.
    private struct Reader: HIDElementReading, @unchecked Sendable {
        let device: IOHIDDevice
        let element: IOHIDElement

        func value() -> Int? { current().map(IOHIDValueGetIntegerValue) }

        func current() -> IOHIDValue? {
            let pointer = UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity: 1)
            defer { pointer.deallocate() }
            guard IOHIDDeviceGetValue(device, element, pointer) == kIOReturnSuccess else { return nil }
            return pointer.pointee.takeUnretainedValue()
        }
    }

    private struct Output: HIDOutputSending, @unchecked Sendable {
        let device: IOHIDDevice

        func send(_ bytes: [UInt8], report number: Int) -> IOReturn {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, number, bytes, bytes.count)
        }
    }
}

extension HIDElementDescription {
    fileprivate init(_ element: IOHIDElement) {
        let kind: Kind = switch IOHIDElementGetType(element) {
        case kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button, kIOHIDElementTypeInput_Axis: .input
        case kIOHIDElementTypeOutput: .output
        default: .other
        }
        self.init(
            usagePage: IOHIDElementGetUsagePage(element), usage: IOHIDElementGetUsage(element), cookie: IOHIDElementGetCookie(element),
            logicalMin: IOHIDElementGetLogicalMin(element), logicalMax: IOHIDElementGetLogicalMax(element), kind: kind,
            report: Report(
                number: Int(IOHIDElementGetReportID(element)), bits: Int(IOHIDElementGetReportSize(element)),
                count: Int(IOHIDElementGetReportCount(element))
            )
        )
    }
}

extension HIDInputValue {
    private static let secondsPerTick: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1_000_000_000
    }()

    /// Nil for makers' own reports, which can be longer than a number.
    fileprivate init?(_ value: IOHIDValue) {
        guard IOHIDValueGetLength(value) <= MemoryLayout<CFIndex>.size else { return nil }
        self.init(
            element: HIDElementDescription(IOHIDValueGetElement(value)), value: IOHIDValueGetIntegerValue(value),
            uptime: Double(IOHIDValueGetTimeStamp(value)) * Self.secondsPerTick
        )
    }
}
