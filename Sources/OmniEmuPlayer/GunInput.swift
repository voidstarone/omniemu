import Foundation
import GunIdentity
import IOKit.hid
import LibretroPlayerLib

/// The connected light guns and what they do.
@MainActor
protocol GunReading: AnyObject {
    /// In player order.
    func states() -> [GunState]
    /// What the guns' buttons do from now on, by slot.
    func use(_ layouts: [Int: GunButtonLayout])
}

/// Reads the light guns through the virtual sticks of the OmniEmuGunHID
/// driver, which carry aim already corrected by OmniEmu's calibration.
@MainActor
final class GunInput: GunReading {
    private final class Gun {
        let slot: Int
        var layout: GunButtonLayout
        var state = GunState()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Gun.bufferSize)
        static let bufferSize = 64

        init(slot: Int, layout: GunButtonLayout) {
            self.slot = slot
            self.layout = layout
        }
        deinit { buffer.deallocate() }
    }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var guns: [IOHIDDevice: Gun] = [:]

    /// What the guns' buttons do, by slot.
    private var layouts: [Int: GunButtonLayout]

    init(layouts: [Int: GunButtonLayout]) {
        self.layouts = layouts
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
            NSLog("OmniEmuPlayer: cannot read the light guns (0x%08x)", UInt32(bitPattern: result))
        }
    }

    /// The connected guns in player order.
    func states() -> [GunState] {
        guns.values.sorted { $0.slot < $1.slot }.map(\.state)
    }

    func use(_ layouts: [Int: GunButtonLayout]) {
        self.layouts = layouts
        for gun in guns.values { gun.layout = layouts[gun.slot] ?? .standard }
    }

    private func attach(_ device: IOHIDDevice) {
        let productID = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int
        guard guns[device] == nil,
              let slot = VirtualGunIdentity.slots.first(where: { VirtualGunIdentity.stickProductID(slot: $0) == productID })
        else { return }
        let gun = Gun(slot: slot, layout: layouts[slot] ?? .standard)
        guns[device] = gun
        IOHIDDeviceRegisterInputReportCallback(device, gun.buffer, Gun.bufferSize, { context, _, _, _, _, report, length in
            guard let context else { return }
            let gun = Unmanaged<Gun>.fromOpaque(context).takeUnretainedValue()
            let report = UnsafeBufferPointer(start: report, count: length)
            if let state = GunState(stickReport: report, layout: gun.layout) { gun.state = state }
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
