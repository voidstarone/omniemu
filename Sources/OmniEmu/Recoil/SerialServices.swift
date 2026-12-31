import Foundation
import IOKit
import IOKit.serial

/// A serial port as the system's registry has it.
struct SerialService: Equatable, Sendable {
    /// What a serial port hangs on.
    struct Ancestor: Equatable, Sendable {
        var vendorID: Int?
        var productID: Int?
        var locationID: Int?
    }

    /// Device node, e.g. "/dev/cu.usbmodem2301".
    var path: String?
    /// Its parent and grandparent, as far as there are any.
    var ancestors: [Ancestor]
}

protocol SerialServiceListing {
    func services() -> [SerialService]
}

/// Only passes on what IOKit says.
struct SerialServiceListerImpl: SerialServiceListing {
    func services() -> [SerialService] {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching(kIOSerialBSDServiceValue),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [SerialService] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { return found }
            // The iterator hands back one retained object per call.
            defer { IOObjectRelease(service) }
            found.append(SerialService(path: property(service, kIOCalloutDeviceKey), ancestors: ancestors(of: service, atMost: 2)))
        }
    }

    private func ancestors(of entry: io_registry_entry_t, atMost count: Int) -> [SerialService.Ancestor] {
        var parent: io_registry_entry_t = 0
        guard count > 0, IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(parent) }
        let ancestor = SerialService.Ancestor(
            vendorID: property(parent, "idVendor"), productID: property(parent, "idProduct"), locationID: property(parent, "locationID")
        )
        return [ancestor] + ancestors(of: parent, atMost: count - 1)
    }

    private func property<Value>(_ entry: io_registry_entry_t, _ key: String) -> Value? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Value
    }
}
