import Foundation
import IOKit
import IOKit.serial

enum RecoilError: Error, LocalizedError {
    case serialOpenFailed(path: String, errno: Int32)
    case serialConfigureFailed(path: String)
    case serialWriteFailed(errno: Int32)
    case serialNotOpen
    case serialUnsupportedBaud(baud: Int)

    var errorDescription: String? {
        switch self {
        case .serialOpenFailed(let path, let errno):
            return "Could not open serial port \(path): errno \(errno)"
        case .serialConfigureFailed(let path):
            return "Could not configure serial port \(path)"
        case .serialWriteFailed(let errno):
            return "Serial write failed: errno \(errno)"
        case .serialNotOpen:
            return "Serial port is not open"
        case .serialUnsupportedBaud(let baud):
            return "Unsupported serial baud rate: \(baud)"
        }
    }
}

/// One USB serial device, as enumerated by IOKit.
struct SerialPortInfo: Equatable, Sendable {
    /// Device node, e.g. "/dev/cu.usbmodem2301".
    let path: String
    let vendorID: Int
    let productID: Int
    /// USB location id, used to give guns a stable 1P/2P ordering.
    let locationID: Int
}

/// Raw serial access, abstracted so devices stay testable.
protocol SerialPortWriting: AnyObject {
    func open(path: String, baud: Int) throws
    func write(_ bytes: [UInt8]) throws
    func close()
}

/// POSIX serial port: raw mode, 8N1, no flow control.
final class POSIXSerialPort: SerialPortWriting {
    private var fd: Int32 = -1

    func open(path: String, baud: Int) throws {
        let speed = try Self.speedConstant(baud)
        close()
        let file = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard file >= 0 else {
            throw RecoilError.serialOpenFailed(path: path, errno: errno)
        }
        var settings = termios()
        guard tcgetattr(file, &settings) == 0 else {
            Darwin.close(file)
            throw RecoilError.serialConfigureFailed(path: path)
        }
        cfmakeraw(&settings)
        cfsetispeed(&settings, speed)
        cfsetospeed(&settings, speed)
        settings.c_cflag |= tcflag_t(CLOCAL | CREAD)
        settings.c_cflag &= ~tcflag_t(CSTOPB | PARENB | CRTSCTS)
        guard tcsetattr(file, TCSANOW, &settings) == 0 else {
            Darwin.close(file)
            throw RecoilError.serialConfigureFailed(path: path)
        }
        // Drop O_NONBLOCK so writes block until the driver accepts them.
        guard fcntl(file, F_SETFL, 0) != -1 else {
            Darwin.close(file)
            throw RecoilError.serialConfigureFailed(path: path)
        }
        fd = file
    }

    func write(_ bytes: [UInt8]) throws {
        guard fd >= 0 else { throw RecoilError.serialNotOpen }
        guard !bytes.isEmpty else { return }
        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeBytes { raw in
                Darwin.write(fd, raw.baseAddress!.advanced(by: written), bytes.count - written)
            }
            let writeErrno = errno
            // A signal interrupted the write before any byte was transferred;
            // retry rather than treating the shot as lost.
            if count < 0, writeErrno == EINTR { continue }
            guard count > 0 else {
                throw RecoilError.serialWriteFailed(errno: writeErrno)
            }
            written += count
        }
    }

    func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    deinit {
        close()
    }

    private static func speedConstant(_ baud: Int) throws -> speed_t {
        switch baud {
        case 9600: return speed_t(B9600)
        case 19200: return speed_t(B19200)
        case 38400: return speed_t(B38400)
        case 57600: return speed_t(B57600)
        case 115200: return speed_t(B115200)
        default: throw RecoilError.serialUnsupportedBaud(baud: baud)
        }
    }
}

/// Enumerates USB serial ports. Injected into drivers so detection can be
/// exercised in tests without touching IOKit.
protocol PortScanning {
    /// All USB CDC serial ports on the system, sorted by location id.
    func scan() -> [SerialPortInfo]
}

extension PortScanning {
    /// Serial ports matching a vendor id and (optionally) product id set.
    func scan(vendorID: Int, productIDs: Set<Int>? = nil) -> [SerialPortInfo] {
        scan().filter {
            $0.vendorID == vendorID && (productIDs == nil || productIDs!.contains($0.productID))
        }
    }
}

/// IOKit-backed port enumeration. Drivers filter by VID/PID; the RS3 Reaper
/// family is predefined in its driver because it must exclude the Retro
/// Shooter hub.
final class IOKitScannerImpl: PortScanning {
    func scan() -> [SerialPortInfo] {
        var ports: [SerialPortInfo] = []
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching(kIOSerialBSDServiceValue) else { return [] }
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            // The iterator hands back one retained object per call; release
            // this one after inspecting it, never the next one.
            defer { IOObjectRelease(service) }
            if let port = inspect(service: service) {
                ports.append(port)
            }
        }
        return ports.sorted { $0.locationID < $1.locationID }
    }

    private func inspect(service: io_registry_entry_t) -> SerialPortInfo? {
        guard let callout = property(service, key: kIOCalloutDeviceKey) as? String,
              callout.contains("usbmodem") else { return nil }
        // IOSerialBSDClient -> IOUSBHostInterface -> IOUSBHostDevice.
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(parent) }
        var deviceEntry: io_registry_entry_t = 0
        if IORegistryEntryGetParentEntry(parent, kIOServicePlane, &deviceEntry) != KERN_SUCCESS {
            deviceEntry = 0
        }
        defer { if deviceEntry != 0 { IOObjectRelease(deviceEntry) } }
        let idSource = deviceEntry != 0 ? deviceEntry : parent

        guard let vendor = (property(idSource, key: "idVendor") as? NSNumber)?.intValue,
              let product = (property(idSource, key: "idProduct") as? NSNumber)?.intValue else { return nil }
        let location = (property(idSource, key: "locationID") as? NSNumber)?.intValue ?? 0
        return SerialPortInfo(path: callout, vendorID: vendor, productID: product, locationID: location)
    }

    private func property(_ entry: io_registry_entry_t, key: String) -> AnyObject? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
