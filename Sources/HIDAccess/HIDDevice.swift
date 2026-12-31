import Foundation
import IOKit.hid

/// One control of an input device, or one thing it can be told.
public struct HIDElementDescription: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case input, output, other
    }

    /// Where in a report it is.
    public struct Report: Equatable, Sendable {
        public var number: Int
        public var bits: Int
        public var count: Int

        public init(number: Int, bits: Int, count: Int) {
            self.number = number
            self.bits = bits
            self.count = count
        }
    }

    public var usagePage: UInt32
    public var usage: UInt32
    /// Tells the elements of one device apart; two guns of one model share
    /// them.
    public var cookie: UInt32
    public var logicalMin: Int
    public var logicalMax: Int
    public var kind: Kind
    public var report: Report?

    public init(
        usagePage: UInt32, usage: UInt32, cookie: UInt32 = 0, logicalMin: Int = 0, logicalMax: Int = 0,
        kind: Kind = .input, report: Report? = nil
    ) {
        self.usagePage = usagePage
        self.usage = usage
        self.cookie = cookie
        self.logicalMin = logicalMin
        self.logicalMax = logicalMax
        self.kind = kind
        self.report = report
    }

    /// Whether an axis tells a place, as light guns and touchscreens do, and
    /// not a movement: mice count from below zero. Small controls do not count.
    public var isAbsolute: Bool { logicalMin >= 0 && logicalMax - logicalMin > Self.absoluteRangeThreshold }

    /// Light guns reach from 0 to 1023.
    public static let absoluteRangeThreshold = 512
}

/// What a control reported.
public struct HIDInputValue: Equatable, Sendable {
    public var element: HIDElementDescription
    public var value: Int
    /// When, in seconds since the Mac started, the clock other input events
    /// carry: whoever handles it may be late.
    public var uptime: TimeInterval

    public init(element: HIDElementDescription, value: Int, uptime: TimeInterval) {
        self.element = element
        self.value = value
        self.uptime = uptime
    }

    /// From 0 to 1 within the control's range; nil when it has none.
    public var normalized: Double? {
        guard element.logicalMax > element.logicalMin else { return nil }
        return Double(value - element.logicalMin) / Double(element.logicalMax - element.logicalMin)
    }
}

/// Asks a device where one of its controls is. From any thread, as the device
/// takes its time to answer.
public protocol HIDElementReading: Sendable {
    func value() -> Int?
}

/// Tells a device something. From any thread, for the same reason.
public protocol HIDOutputSending: Sendable {
    /// - Parameter number: 0 for a device that does not number its reports.
    func send(_ bytes: [UInt8], report number: Int) -> IOReturn
}

/// A connected input device. Two are the same only when they are identical.
@MainActor
public protocol HIDDevice: AnyObject {
    var info: HIDDeviceInfo { get }
    var elements: [HIDElementDescription] { get }
    var output: HIDOutputSending { get }
    /// Reports every change from now on.
    /// - Parameter exclusively: keeps it from every other program and macOS.
    func open(exclusively: Bool, onValue: @escaping @MainActor (HIDInputValue) -> Void) throws(HIDOpenError)
    /// Passes on whole reports, each with its number first.
    func openForReports(_ onReport: @escaping @MainActor ([UInt8]) -> Void) throws(HIDOpenError)
    /// Nothing is reported afterwards. A device that is not open stays so.
    func close()
    /// Where these are now, except those that never reported anything.
    func currentValues(of elements: [HIDElementDescription]) -> [HIDInputValue]
    func reader(of element: HIDElementDescription) -> HIDElementReading?
}

extension HIDDevice {
    public var id: ObjectIdentifier { ObjectIdentifier(self) }

    public func open(onValue: @escaping @MainActor (HIDInputValue) -> Void) throws(HIDOpenError) {
        try open(exclusively: false, onValue: onValue)
    }
}

/// Hands out input devices as they come and go.
@MainActor
public protocol HIDDeviceAccessing: AnyObject {
    /// Those there now; none before `start`.
    var devices: [HIDDevice] { get }
    var isRunning: Bool { get }
    /// Also called for each device already there, after `start` returned.
    var onAttach: ((HIDDevice) -> Void)? { get set }
    /// Passes the same object as `onAttach` did. Whoever opened it closes it.
    var onDetach: ((HIDDevice) -> Void)? { get set }
    /// Returns what went wrong. It runs all the same, as the user may still
    /// allow OmniEmu to read input devices.
    @discardableResult
    func start() -> HIDOpenError?
    /// Must be called before it is let go. Devices stay open.
    func stop()
}

/// When input is passed on.
public enum HIDDelivery: Sendable {
    /// While macOS still delivers it, for the least delay. The receiver must
    /// not close the device then.
    case immediately
    /// Right after that, when the receiver may do anything.
    case afterwards
}
