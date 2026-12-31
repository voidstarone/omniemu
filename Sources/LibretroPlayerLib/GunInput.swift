import GunIdentity
import HIDAccess

/// The connected light guns and what they do.
@MainActor
public protocol GunReading: AnyObject {
    /// In player order.
    func states() -> [GunState]
    /// What the guns' buttons do from now on, by slot.
    func use(_ layouts: [Int: GunButtonLayout])
}

/// Guns from several places as one, those of the first before the others.
@MainActor
public final class JoinedGuns: GunReading {
    private let readers: [GunReading]

    public init(_ readers: [GunReading]) { self.readers = readers }

    public func states() -> [GunState] { readers.flatMap { $0.states() } }
    public func use(_ layouts: [Int: GunButtonLayout]) { readers.forEach { $0.use(layouts) } }
}

/// Reads the light guns through the virtual sticks of the OmniEmuGunHID
/// driver, which carry aim already corrected by OmniEmu's calibration. Lives
/// as long as the process.
@MainActor
public final class GunInput: GunReading {
    private struct Gun {
        let slot: Int
        var state = GunState()
    }

    private let access: HIDDeviceAccessing
    private let log: (String) -> Void
    private var guns: [ObjectIdentifier: Gun] = [:]
    /// What the guns' buttons do, by slot.
    private var layouts: [Int: GunButtonLayout]

    /// The driver's sticks.
    public static let matches = VirtualGunIdentity.slots.compactMap(VirtualGunIdentity.stickProductID(slot:)).map {
        HIDDeviceMatch.model(vendorID: VirtualGunIdentity.vendorID, productID: $0)
    }

    /// - Parameter access: to `matches`.
    public init(access: HIDDeviceAccessing, layouts: [Int: GunButtonLayout], log: @escaping (String) -> Void) {
        self.access = access
        self.layouts = layouts
        self.log = log
        access.onAttach = { [weak self] in self?.attach($0) }
        access.onDetach = { [weak self] in self?.detach($0) }
        if let error = access.start() { report(error) }
    }

    /// The connected guns in player order.
    public func states() -> [GunState] {
        guns.values.sorted { $0.slot < $1.slot }.map(\.state)
    }

    public func use(_ layouts: [Int: GunButtonLayout]) { self.layouts = layouts }

    private func attach(_ device: HIDDevice) {
        guard guns[device.id] == nil,
              let slot = VirtualGunIdentity.slots.first(where: { VirtualGunIdentity.stickProductID(slot: $0) == device.info.productID })
        else { return }
        let id = device.id
        do {
            try device.openForReports { [weak self] in self?.take($0, from: id) }
            guns[id] = Gun(slot: slot)
        } catch {
            report(error)
        }
    }

    private func detach(_ device: HIDDevice) {
        guard guns.removeValue(forKey: device.id) != nil else { return }
        device.close()
    }

    private func take(_ report: [UInt8], from id: ObjectIdentifier) {
        guard let slot = guns[id]?.slot,
              let state = GunState(stickReport: report, layout: layouts[slot] ?? .standard) else { return }
        guns[id]?.state = state
    }

    private func report(_ error: HIDOpenError) {
        log("OmniEmuPlayer: cannot read the light guns (0x\(String(UInt32(bitPattern: error.status), radix: 16)))")
    }
}
