import Foundation
import IOKit.hid

/// What an input device says of itself. It need not be open for that, for
/// which macOS would ask the user's permission.
public struct HIDDeviceInfo: Equatable, Sendable {
    public var name: String?
    public var manufacturer: String?
    public var serial: String?
    /// "USB" or "Bluetooth", for example.
    public var transport: String?
    public var vendorID: Int
    public var productID: Int
    public var version: Int
    /// Where it is plugged in.
    public var locationID: Int
    public var isBuiltIn: Bool
    /// What it is most of all, of the generic desktop page.
    public var primaryUsage: Int?
    /// Tells it from every other device for as long as it is connected.
    public var registryID: UInt64?

    public init(
        name: String? = nil, manufacturer: String? = nil, serial: String? = nil, transport: String? = nil,
        vendorID: Int = 0, productID: Int = 0, version: Int = 0, locationID: Int = 0, isBuiltIn: Bool = false,
        primaryUsage: Int? = nil, registryID: UInt64? = nil
    ) {
        self.name = name
        self.manufacturer = manufacturer
        self.serial = serial
        self.transport = transport
        self.vendorID = vendorID
        self.productID = productID
        self.version = version
        self.locationID = locationID
        self.isBuiltIn = isBuiltIn
        self.primaryUsage = primaryUsage
        self.registryID = registryID
    }
}

/// Which devices are meant. Usages are those of the generic desktop page
/// unless they come with another one.
public enum HIDDeviceMatch: Equatable, Sendable {
    case model(vendorID: Int, productID: Int)
    /// It has this usage among others.
    case usage(Int)
    case primaryUsage(Int)
    case usageOnPage(Int, usage: Int)
    case vendor(Int)
    /// Pointers, keyboards, gamepads and everything else of that page.
    case genericDesktop
}

/// Lists the input devices that are connected now.
public protocol HIDDeviceListing: Sendable {
    /// Those that fit any of the matches, in no particular order.
    func devices(matching matches: [HIDDeviceMatch]) -> [HIDDeviceInfo]
}

/// Knows some of the input devices, and when one comes or goes.
@MainActor
public protocol HIDDeviceMonitoring: AnyObject {
    var devices: [HIDDeviceInfo] { get }
    /// Also called once for each device already there.
    var onChange: (() -> Void)? { get set }
    func start()
    /// Must be called before the monitor is let go.
    func stop()
}

/// How sending a report to a device went.
public struct HIDReportResult: Equatable, Sendable {
    public var device: HIDDeviceInfo
    public var status: IOReturn

    public init(device: HIDDeviceInfo, status: IOReturn) {
        self.device = device
        self.status = status
    }
}

public struct HIDOpenError: Error, Equatable {
    public var status: IOReturn

    public init(status: IOReturn) { self.status = status }
}

/// Sends feature reports, whose first byte is the report's number.
public protocol HIDFeatureReportSending {
    /// - Parameter report: nil leaves the device out.
    func send(to matches: [HIDDeviceMatch], report: (HIDDeviceInfo) -> [UInt8]?) throws(HIDOpenError) -> [HIDReportResult]
}

// MARK: - The Mac's own. These only pass on what IOKit says.

public struct HIDDeviceListerImpl: HIDDeviceListing {
    private let accepts: @Sendable (IOHIDDevice) -> Bool

    /// - Parameter accepts: a question only the device itself can answer.
    public init(accepting accepts: @escaping @Sendable (IOHIDDevice) -> Bool) { self.accepts = accepts }

    public func devices(matching matches: [HIDDeviceMatch]) -> [HIDDeviceInfo] {
        IOHIDManager.make(matching: matches).connected.filter(accepts).map(HIDDeviceInfo.init)
    }
}

public struct HIDFeatureReportSenderImpl: HIDFeatureReportSending {
    public init() {}

    public func send(to matches: [HIDDeviceMatch], report: (HIDDeviceInfo) -> [UInt8]?) throws(HIDOpenError) -> [HIDReportResult] {
        let manager = IOHIDManager.make(matching: matches), options = IOOptionBits(kIOHIDOptionsTypeNone)
        // Not for this alone, so that emulators can read the devices meanwhile.
        let status = IOHIDManagerOpen(manager, options)
        defer { IOHIDManagerClose(manager, options) }
        guard status == kIOReturnSuccess else { throw HIDOpenError(status: status) }
        return manager.connected.compactMap { device in
            let info = HIDDeviceInfo(device)
            guard let bytes = report(info), let number = bytes.first else { return nil }
            return HIDReportResult(device: info, status: IOHIDDeviceSetReport(
                device, kIOHIDReportTypeFeature, CFIndex(number), bytes, bytes.count
            ))
        }
    }
}

@MainActor
public final class HIDDeviceMonitorImpl: HIDDeviceMonitoring {
    public var onChange: (() -> Void)?
    public var devices: [HIDDeviceInfo] { manager?.connected.map(HIDDeviceInfo.init) ?? [] }

    private let matches: [HIDDeviceMatch]
    private let runLoop: CFRunLoop
    private var manager: IOHIDManager?

    /// - Parameter runLoop: the main one, on which it reports.
    public init(matching matches: [HIDDeviceMatch], on runLoop: CFRunLoop) {
        self.matches = matches
        self.runLoop = runLoop
    }

    public func start() {
        guard manager == nil else { return }
        let manager = IOHIDManager.make(matching: matches)
        let changed: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            // On the main run loop, and `stop` ends the callbacks before the
            // monitor goes.
            MainActor.assumeIsolated {
                Unmanaged<HIDDeviceMonitorImpl>.fromOpaque(context).takeUnretainedValue().onChange?()
            }
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, changed, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, changed, context)
        IOHIDManagerScheduleWithRunLoop(manager, runLoop, CFRunLoopMode.commonModes.rawValue)
        self.manager = manager
    }

    public func stop() {
        guard let manager else { return }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, runLoop, CFRunLoopMode.commonModes.rawValue)
        self.manager = nil
    }
}

extension IOHIDManager {
    static func make(matching matches: [HIDDeviceMatch]) -> IOHIDManager {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches.map(\.properties) as CFArray)
        return manager
    }

    var connected: Set<IOHIDDevice> { IOHIDManagerCopyDevices(self) as? Set<IOHIDDevice> ?? [] }
}

extension HIDDeviceMatch {
    fileprivate var properties: [String: Int] {
        switch self {
        case .model(let vendorID, let productID): [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: productID]
        case .usage(let usage): [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: usage]
        case .primaryUsage(let usage): [kIOHIDPrimaryUsagePageKey: kHIDPage_GenericDesktop, kIOHIDPrimaryUsageKey: usage]
        case .usageOnPage(let page, let usage): [kIOHIDDeviceUsagePageKey: page, kIOHIDDeviceUsageKey: usage]
        case .vendor(let vendorID): [kIOHIDVendorIDKey: vendorID]
        case .genericDesktop: [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop]
        }
    }
}

extension HIDDeviceInfo {
    public init(_ device: IOHIDDevice) {
        func property<Value>(_ key: String) -> Value? { IOHIDDeviceGetProperty(device, key as CFString) as? Value }
        self.init(
            name: property(kIOHIDProductKey), manufacturer: property(kIOHIDManufacturerKey),
            serial: property(kIOHIDSerialNumberKey), transport: property(kIOHIDTransportKey),
            vendorID: property(kIOHIDVendorIDKey) ?? 0, productID: property(kIOHIDProductIDKey) ?? 0,
            version: property(kIOHIDVersionNumberKey) ?? 0, locationID: property(kIOHIDLocationIDKey) ?? 0,
            isBuiltIn: property(kIOHIDBuiltInKey) ?? false, primaryUsage: property(kIOHIDPrimaryUsageKey),
            registryID: property("RegistryEntryID")
        )
    }
}
