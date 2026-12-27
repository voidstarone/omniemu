import Foundation
import GunIdentity
import IOKit.hid
import LibretroPlayerLib

/// Reads the light guns through the virtual sticks of the MamerGunHID
/// driver, which carry aim already corrected by Mamer's calibration.
@MainActor
final class GunInput {
    private final class Gun {
        let slot: Int
        var state = GunState()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Gun.bufferSize)
        static let bufferSize = 64

        init(slot: Int) { self.slot = slot }
        deinit { buffer.deallocate() }
    }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var guns: [IOHIDDevice: Gun] = [:]

    init() {
        let sticks = VirtualGunIdentity.slots.compactMap(VirtualGunIdentity.stickProductID(slot:)).map {
            [kIOHIDVendorIDKey: VirtualGunIdentity.vendorID, kIOHIDProductIDKey: $0]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, sticks as CFArray)
        // Lives as long as the process, so the callbacks cannot outlive it.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            GunInput.with(context) { $0.attach(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            GunInput.with(context) { $0.guns[device] = nil }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            NSLog("MamerPlayer: cannot read the light guns (0x%08x)", UInt32(bitPattern: result))
        }
    }

    /// The connected guns in player order.
    func states() -> [GunState] {
        guns.values.sorted { $0.slot < $1.slot }.map(\.state)
    }

    private func attach(_ device: IOHIDDevice) {
        let productID = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int
        guard guns[device] == nil,
              let slot = VirtualGunIdentity.slots.first(where: { VirtualGunIdentity.stickProductID(slot: $0) == productID })
        else { return }
        let gun = Gun(slot: slot)
        guns[device] = gun
        IOHIDDeviceRegisterInputReportCallback(device, gun.buffer, Gun.bufferSize, { context, _, _, _, _, report, length in
            guard let context,
                  let state = GunState(stickReport: UnsafeBufferPointer(start: report, count: length)) else { return }
            Unmanaged<Gun>.fromOpaque(context).takeUnretainedValue().state = state
        }, Unmanaged.passUnretained(gun).toOpaque())
    }

    /// HID callbacks arrive on the main run loop.
    private nonisolated static func with(_ context: UnsafeMutableRawPointer?, _ work: @MainActor @Sendable (GunInput) -> Void) {
        guard let context else { return }
        let address = UInt(bitPattern: context)
        MainActor.assumeIsolated {
            guard let context = UnsafeMutableRawPointer(bitPattern: address) else { return }
            work(Unmanaged<GunInput>.fromOpaque(context).takeUnretainedValue())
        }
    }
}
