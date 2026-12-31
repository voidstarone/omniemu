import Foundation
import GunIdentity
import HIDAccess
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
    private var sticks: [Int: HIDDevice] = [:]
    private var mice: [ObjectIdentifier: HIDDevice] = [:]
    private let access: HIDDeviceAccessing

    /// The driver's devices.
    static let matches = [HIDDeviceMatch.vendor(VirtualGunIdentity.vendorID)]

    /// - Parameter access: to `matches`.
    init(access: HIDDeviceAccessing) {
        self.access = access
        access.onAttach = { [weak self] in self?.attach($0) }
        access.onDetach = { [weak self] in self?.detach($0) }
    }

    private static let buttons = GunPadButton.allCases.reduce(into: [Int: PadControl]()) { $0[$1.rawButton] = $1.control }

    func start() {
        guard !access.isRunning else { return }
        connectedSlots = []
        if let error = access.start() {
            NSLog("OmniEmu: cannot read the guns' buttons (%#x)", error.status)
        }
    }

    func stop() {
        access.stop()
        (Array(sticks.values) + Array(mice.values)).forEach { $0.close() }
        sticks = [:]
        mice = [:]
        held = [:]
    }

    private static func slot(of device: HIDDevice) -> Int? {
        VirtualGunIdentity.slots.first { VirtualGunIdentity.stickProductID(slot: $0) == device.info.productID }
    }

    private func attach(_ device: HIDDevice) {
        if VirtualGunIdentity.mouseProductIDs.contains(device.info.productID) { return silence(device) }
        guard let slot = Self.slot(of: device), sticks[slot] == nil,
              (try? device.open { [weak self] in self?.received($0, from: slot) }) != nil else { return }
        sticks[slot] = device
        connectedSlots.insert(slot)
        onConnectionChange?()
    }

    private func silence(_ mouse: HIDDevice) {
        do {
            try mouse.open(exclusively: true) { _ in }
            mice[mouse.id] = mouse
        } catch {
            NSLog("OmniEmu: a gun's trigger still clicks while its buttons are set (%#x)", error.status)
        }
    }

    private func detach(_ device: HIDDevice) {
        mice.removeValue(forKey: device.id)?.close()
        guard let slot = Self.slot(of: device), sticks[slot] === device else { return }
        sticks[slot] = nil
        device.close()
        connectedSlots.remove(slot)
        if held.removeValue(forKey: slot) != nil { onChange?(held) }
        onConnectionChange?()
    }

    private func received(_ value: HIDInputValue, from slot: Int) {
        // HID numbers buttons from 1.
        guard value.element.usagePage == UInt32(kHIDPage_Button),
              let control = Self.buttons[Int(value.element.usage) - 1] else { return }
        var pressed = held[slot] ?? []
        if value.value != 0 { pressed.insert(control) } else { pressed.remove(control) }
        guard pressed != held[slot] ?? [] else { return }
        held[slot] = pressed.isEmpty ? nil : pressed
        onChange?(held)
    }
}
