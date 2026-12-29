import Foundation
import GunCalibrationLib
import GunIdentity
import IOKit.hid

/// Reports what is held on the players' guns while a rebind screen is open.
@MainActor
protocol GunPressMonitor: AnyObject {
    /// Slots of the guns that were there when last looked.
    var connectedSlots: Set<Int> { get }
    var onConnectionChange: (() -> Void)? { get set }
    /// Called with everything held, by slot, each time it changes.
    var onChange: (([Int: Set<PadControl>]) -> Void)? { get set }
    func start()
    func stop()
}

/// Reads the virtual sticks of the OmniEmuGunHID driver, the same devices the
/// emulators read. The virtual mice beside them move and click the system
/// pointer, so they are held exclusively meanwhile: a trigger pull would
/// otherwise click whatever the gun points at.
@MainActor
final class GunPressMonitorImpl: GunPressMonitor {
    private(set) var connectedSlots: Set<Int> = []
    var onConnectionChange: (() -> Void)?
    var onChange: (([Int: Set<PadControl>]) -> Void)?

    private var held: [Int: Set<PadControl>] = [:]
    private var sessions: [Int: HIDDeviceSession<GunPressMonitorImpl>] = [:]
    private var mice: [IOHIDDevice: HIDDeviceSession<GunPressMonitorImpl>] = [:]
    private lazy var monitor = HIDDeviceMonitor(
        matching: [kIOHIDVendorIDKey: VirtualGunIdentity.vendorID],
        onAttach: { [weak self] in self?.attach($0) },
        onDetach: { [weak self] in self?.detach($0) }
    )

    private static let buttons = GunPadButton.allCases.reduce(into: [Int: PadControl]()) { $0[$1.rawButton] = $1.control }

    func start() {
        guard !monitor.isRunning else { return }
        connectedSlots = []
        let result = monitor.start()
        if result != kIOReturnSuccess {
            NSLog("OmniEmu: cannot read the guns' buttons (%#x)", result)
        }
    }

    func stop() {
        monitor.stop()
        sessions.values.forEach { $0.close() }
        sessions = [:]
        mice.values.forEach { $0.close() }
        mice = [:]
        held = [:]
    }

    private static func slot(of device: IOHIDDevice) -> Int? {
        let productID = Int(IOHIDDeviceInfo.productID(of: device))
        return VirtualGunIdentity.slots.first { VirtualGunIdentity.stickProductID(slot: $0) == productID }
    }

    private func attach(_ device: IOHIDDevice) {
        guard monitor.isRunning else { return }
        if VirtualGunIdentity.mouseProductIDs.contains(Int(IOHIDDeviceInfo.productID(of: device))) { return silence(device) }
        guard let slot = Self.slot(of: device), sessions[slot] == nil else { return }
        let session = HIDDeviceSession(device: device, owner: self) { $0.received($1, from: slot) }
        guard session.open() == kIOReturnSuccess else { return }
        sessions[slot] = session
        connectedSlots.insert(slot)
        onConnectionChange?()
    }

    private func silence(_ mouse: IOHIDDevice) {
        guard mice[mouse] == nil else { return }
        let session = HIDDeviceSession(device: mouse, owner: self) { _, _ in }
        let result = session.open(options: IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard result == kIOReturnSuccess else {
            return NSLog("OmniEmu: a gun's trigger still clicks while its buttons are set (%#x)", result)
        }
        mice[mouse] = session
    }

    private func detach(_ device: IOHIDDevice) {
        mice.removeValue(forKey: device)?.close()
        guard let slot = Self.slot(of: device), let session = sessions.removeValue(forKey: slot) else { return }
        session.close()
        connectedSlots.remove(slot)
        if held.removeValue(forKey: slot) != nil { onChange?(held) }
        onConnectionChange?()
    }

    private func received(_ value: HIDValueSnapshot, from slot: Int) {
        // HID numbers buttons from 1.
        guard sessions[slot] != nil, value.usagePage == UInt32(kHIDPage_Button),
              let control = Self.buttons[Int(value.usage) - 1] else { return }
        var pressed = held[slot] ?? []
        if value.intValue != 0 { pressed.insert(control) } else { pressed.remove(control) }
        guard pressed != held[slot] ?? [] else { return }
        held[slot] = pressed.isEmpty ? nil : pressed
        onChange?(held)
    }
}
