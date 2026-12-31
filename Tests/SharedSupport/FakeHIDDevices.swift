import HIDAccess
import IOKit.hid
import os

/// An input device the test uses.
@MainActor
final class FakeHIDDevice: HIDDevice {
    /// Keeps what it is told, from any thread.
    final class Output: HIDOutputSending {
        private let sent = OSAllocatedUnfairLock(initialState: [[UInt8]]())

        var reports: [[UInt8]] { sent.withLock { $0 } }

        func send(_ bytes: [UInt8], report number: Int) -> IOReturn {
            sent.withLock { $0.append(bytes) }
            return kIOReturnSuccess
        }
    }

    struct Reader: HIDElementReading {
        let place: Int

        func value() -> Int? { place }
    }

    let info: HIDDeviceInfo
    let elements: [HIDElementDescription]
    let told = Output()
    /// Where its controls are, by cookie.
    var current: [UInt32: Int] = [:]
    /// Another program has it.
    var refusesExclusive = false
    var refusesAll = false
    private(set) var isOpen = false
    private(set) var isExclusive = false
    private(set) var closings = 0
    private var onValue: ((HIDInputValue) -> Void)?
    private var onReport: (([UInt8]) -> Void)?

    init(_ info: HIDDeviceInfo, elements: [HIDElementDescription] = []) {
        self.info = info
        self.elements = elements
    }

    var output: HIDOutputSending { told }

    func open(exclusively: Bool, onValue: @escaping @MainActor (HIDInputValue) -> Void) throws(HIDOpenError) {
        if refusesAll || exclusively && refusesExclusive { throw HIDOpenError(status: kIOReturnExclusiveAccess) }
        isExclusive = exclusively
        isOpen = true
        self.onValue = onValue
    }

    func openForReports(_ onReport: @escaping @MainActor ([UInt8]) -> Void) throws(HIDOpenError) {
        if refusesAll { throw HIDOpenError(status: kIOReturnNotPermitted) }
        isOpen = true
        self.onReport = onReport
    }

    func close() {
        closings += 1
        isOpen = false
        onValue = nil
        onReport = nil
    }

    func currentValues(of elements: [HIDElementDescription]) -> [HIDInputValue] {
        elements.compactMap { element in current[element.cookie].map { HIDInputValue(element: element, value: $0, uptime: 0) } }
    }

    func reader(of element: HIDElementDescription) -> HIDElementReading? { current[element.cookie].map(Reader.init) }

    /// Moves or presses one of its controls.
    func report(_ page: Int, _ usage: Int, _ value: Int, at uptime: Double = 0) {
        guard let element = elements.first(where: { $0.usagePage == UInt32(page) && $0.usage == UInt32(usage) }) else { return }
        onValue?(HIDInputValue(element: element, value: value, uptime: uptime))
    }

    func report(_ bytes: [UInt8]) { onReport?(bytes) }
}

/// Devices the test plugs in and out.
@MainActor
final class FakeHIDAccess: HIDDeviceAccessing {
    private var connected: [HIDDevice]
    private(set) var isRunning = false
    var onAttach: ((HIDDevice) -> Void)?
    var onDetach: ((HIDDevice) -> Void)?
    /// Starting goes wrong, as without the user's permission.
    var error: HIDOpenError?

    init(_ connected: [HIDDevice] = []) { self.connected = connected }

    var devices: [HIDDevice] { isRunning ? connected : [] }

    func start() -> HIDOpenError? {
        guard !isRunning else { return nil }
        isRunning = true
        connected.forEach { onAttach?($0) }
        return error
    }

    func stop() { isRunning = false }

    func plugIn(_ device: HIDDevice) {
        connected.append(device)
        if isRunning { onAttach?(device) }
    }

    func unplug(_ device: HIDDevice) {
        connected.removeAll { $0 === device }
        if isRunning { onDetach?(device) }
    }
}
