import Foundation
import GunIdentity
import IOKit
import IOKit.usb
import IOKit.usb.IOUSBLib

/// Standard GET_DESCRIPTOR control requests on a gun's default pipe.
public protocol RetroShooterUSBTransport: AnyObject {
    var manufacturerStringIndex: UInt8 { get }
    var productStringIndex: UInt8 { get }
    var serialStringIndex: UInt8 { get }
    func getDescriptor(type: UInt8, index: UInt8, languageID: UInt16, length: UInt16) throws -> [UInt8]
}

/// IOUSBLib device interface used WITHOUT opening the device: default-pipe
/// requests need no exclusive access, so this coexists with the
/// OmniEmuGunHID driver, the HID stack and the CDC serial driver.
public final class RetroShooterUSBTransportImpl: RetroShooterUSBTransport {
    private typealias DeviceInterface = UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>?>
    private let device: DeviceInterface
    public let manufacturerStringIndex: UInt8
    public let productStringIndex: UInt8
    public let serialStringIndex: UInt8

    // kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID and
    // kIOUSBDeviceInterfaceID: the C macros are not imported into Swift.
    private static func userClientTypeID() -> CFUUID {
        CFUUIDGetConstantUUIDWithBytes(nil, 0x9D, 0xC7, 0xB7, 0x80, 0x9E, 0xC0, 0x11, 0xD4,
                                       0xA5, 0x4F, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)
    }
    private static func plugInInterfaceID() -> CFUUID {
        CFUUIDGetConstantUUIDWithBytes(nil, 0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
                                       0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F)
    }
    private static func deviceInterfaceID() -> CFUUID {
        CFUUIDGetConstantUUIDWithBytes(nil, 0x5C, 0x81, 0x87, 0xD0, 0x9E, 0xF3, 0x11, 0xD4,
                                       0x8B, 0x45, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)
    }

    /// `service` is borrowed: the plug-in interface keeps its own reference
    /// to the device, so the caller still owns `service` and releases it
    /// (`IOObjectRelease`) once this initializer returns or throws.
    public init(service: io_service_t) throws {
        func index(_ key: String) -> UInt8 {
            let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber
            return value?.uint8Value ?? 0
        }
        manufacturerStringIndex = index("iManufacturer")
        productStringIndex = index("iProduct")
        serialStringIndex = index("iSerialNumber")
        guard manufacturerStringIndex != 0, productStringIndex != 0 else {
            throw OnGunCalibrationError("gun has no manufacturer/product string; the calibration channel needs both")
        }

        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        let kr = IOCreatePlugInInterfaceForService(
            service, Self.userClientTypeID(), Self.plugInInterfaceID(), &plugIn, &score)
        guard kr == KERN_SUCCESS, let plugIn, let plugInTable = plugIn.pointee?.pointee else {
            throw OnGunCalibrationError("cannot reach the gun's USB device (0x\(String(UInt32(bitPattern: kr), radix: 16)))")
        }
        defer { _ = plugInTable.Release(plugIn) }

        var raw: LPVOID?
        let hr = plugInTable.QueryInterface(plugIn, CFUUIDGetUUIDBytes(Self.deviceInterfaceID()), &raw)
        guard hr == 0, let raw else {
            throw OnGunCalibrationError("USB device interface unavailable (\(hr))")
        }
        device = raw.assumingMemoryBound(to: UnsafeMutablePointer<IOUSBDeviceInterface>?.self)
    }

    deinit { _ = device.pointee?.pointee.Release(device) }

    public func getDescriptor(type: UInt8, index: UInt8, languageID: UInt16, length: UInt16) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: Int(length))
        let device = self.device
        let (status, done): (IOReturn, UInt32) = buffer.withUnsafeMutableBytes { bytes in
            var request = IOUSBDevRequest(
                bmRequestType: 0x80, // device-to-host, standard, device
                bRequest: 0x06, // GET_DESCRIPTOR
                wValue: UInt16(type) << 8 | UInt16(index),
                wIndex: languageID,
                wLength: length,
                pData: bytes.baseAddress,
                wLenDone: 0)
            let kr = device.pointee!.pointee.DeviceRequest(device, &request)
            return (kr, request.wLenDone)
        }
        guard status == kIOReturnSuccess else {
            throw OnGunCalibrationError("GET_DESCRIPTOR(\(type), \(index)) failed: 0x\(String(UInt32(bitPattern: status), radix: 16))")
        }
        return Array(buffer.prefix(Int(done)))
    }
}

/// Finds guns in the IORegistry; no USB traffic.
public enum RetroShooterUSBLocator {
    public static let vendorID = PhysicalGunIdentity.vendorID

    /// The gun's IOUSBHostDevice. The caller owns the returned reference
    /// and must `IOObjectRelease` it.
    public static func service(productID: Int) throws -> io_service_t {
        let matching = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        matching["idVendor"] = vendorID
        matching["idProduct"] = productID
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else {
            throw OnGunCalibrationError(String(format: "gun %04x:%04x not connected", vendorID, productID))
        }
        return service
    }

    public static func describe(_ service: io_service_t) -> String {
        func property(_ key: String) -> String {
            guard let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() else { return "?" }
            return "\(value)"
        }
        return "\(property("USB Product Name")) serial=\(property("USB Serial Number")) "
            + "iManufacturer=\(property("iManufacturer")) iProduct=\(property("iProduct")) "
            + "location=\(property("locationID"))"
    }
}
