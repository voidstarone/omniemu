import AppKit
import GunIdentity
import IOKit
import IOKit.hid
import ServiceManagement

/// Input Monitoring through IOHIDCheckAccess / IOHIDRequestAccess.
@MainActor
final class InputMonitoringPermissionImpl: InputMonitoringPermission {
    var access: InputMonitoringAccess {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: return .granted
        case kIOHIDAccessTypeDenied: return .denied
        default: return .notDetermined
        }
    }

    func request() {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }
}

/// Finds RetroShooter guns in the USB registry. Reading the registry needs
/// no privacy permission (opening a HID device would need Input
/// Monitoring), and the USB device stays visible while the driver
/// extension owns the gun's HID interfaces.
@MainActor
final class ConnectedGunDetectorImpl: ConnectedGunDetecting {
    private let productIDs: Set<Int>

    init(productIDs: Set<Int> = PhysicalGunIdentity.rs3ReaperProductIDs) {
        self.productIDs = productIDs
    }

    func isGunConnected() -> Bool {
        guard let matching = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return false }
        matching["idVendor"] = PhysicalGunIdentity.vendorID
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }

        var found = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let property = IORegistryEntryCreateCFProperty(service, "idProduct" as CFString, kCFAllocatorDefault, 0)
            if let productID = property?.takeRetainedValue() as? Int, productIDs.contains(productID) {
                found = true
            }
        }
        return found
    }
}

/// Opens System Settings at the pane a setup step needs.
@MainActor
final class SystemSettingsOpenerImpl: SystemSettingsOpening {
    private static let inputMonitoringURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    )!

    private let links: LinkOpening

    init(links: LinkOpening) {
        self.links = links
    }

    func open(_ pane: SystemSettingsPane) {
        switch pane {
        case .inputMonitoring:
            links.open(Self.inputMonitoringURL)
        case .loginItemsAndExtensions:
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
