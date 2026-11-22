import Foundation

/// Shared recoil defaults.
enum RecoilDefaults {
    /// Bullets in a full clip, used when a gun or game reports no ammo count.
    static let clipSize = 5
}

/// What a light gun can physically do. Sessions route actions only to guns
/// that advertise the matching capability.
enum RecoilCapability: Hashable, Sendable {
    /// Fires recoil once (assumed; every device driver supports this).
    case recoil
    /// The recoil command itself carries the remaining bullet count
    /// (e.g. RS3 "Z1"..."Z5" fire and set LEDs in one command).
    case ammoInRecoil
    /// Side LEDs or similar display a bullet count.
    case ammoLED
    /// Slide/hammer can be held back and released (reload state).
    case slideControl
    /// Rumble motor (damage feedback).
    case rumble
    /// Screen aspect mode commands.
    case screenMode
}

/// Typed feedback actions, translated by each driver into brand commands.
enum GunAction: Equatable, Sendable {
    /// Enter external control mode (serial commands take over).
    case enterControlMode
    /// Exit external control mode (gun returns to self-control).
    case exitControlMode
    /// Fire recoil once. The ammo count is meaningful only to drivers with
    /// `.ammoInRecoil`.
    case recoil(ammo: Int?)
    /// Show remaining bullets on LEDs/display, 0...5+.
    case ledAmmo(Int)
    /// Hold slide back (reload state) / return it.
    case slideHold
    case slideReturn
    /// Rumble once (damage feedback).
    case rumble
    case screen16x9
    case screen4x3
}

/// One detected or configured gun. The 1-based player slot and its display
/// label ("P1", "P2"...) are assigned by the service before devices are
/// built, so per-player drivers (e.g. Retro Shooter's "0E"/"aF") know their
/// slot. Drivers route on `playerIndex`, never on the display label.
struct GunDeviceDescriptor: Equatable, Sendable {
    /// The driver's stable id, e.g. "rs3-reaper".
    let driverTypeID: String
    /// Serial device node, e.g. "/dev/cu.usbmodem2301".
    let serialPath: String
    let vendorID: Int
    let productID: Int
    /// USB location id, used for stable gun ordering.
    let locationID: Int
    /// "P1", "P2"... — display label; does not drive routing.
    var playerLabel: String = ""
    /// 1-based player slot, 0 when not assigned (e.g. a bare descriptor).
    var playerIndex: Int = 0
}

/// A controllable light gun. Drivers translate `GunAction` into their
/// brand-specific serial commands; `sendRaw` passes MAMEHooker INI `cmw`
/// bytes through untouched.
protocol LightGunDevice: AnyObject {
    var descriptor: GunDeviceDescriptor { get }
    var capabilities: Set<RecoilCapability> { get }
    func open() throws
    func perform(_ action: GunAction) throws
    func sendRaw(_ bytes: [UInt8]) throws
    func close()
}

/// A light gun brand or protocol family. One driver per brand; the registry
/// discovers attached guns by running every registered driver and lets a
/// driver claim serial ports by VID/PID. New brands are added by registering
/// a driver — built-in in code, or via a JSON plugin file (GenericSerialDriver).
protocol LightGunDriver: AnyObject {
    /// Stable id, e.g. "rs3-reaper". Matches config `driver` overrides and
    /// plugin `typeID`s.
    var typeID: String { get }
    /// Human-readable brand name for status lines.
    var displayName: String { get }
    /// Serial baud rate the brand speaks.
    var baudRate: Int { get }
    /// Finds attached guns of this type. Called with the set of serial paths
    /// already claimed by higher-priority drivers.
    func detect(claimedPaths: Set<String>) -> [GunDeviceDescriptor]
    /// Builds the device for a descriptor this driver produced (or one the
    /// user pinned to this driver in config). The driver's `baudRate` is
    /// passed in so the device always speaks at the rate the driver declares.
    func makeDevice(descriptor: GunDeviceDescriptor, baudRate: Int) -> LightGunDevice
}

/// Holds all registered drivers and resolves gun descriptors to devices.
/// Driver order is claim priority: earlier drivers get first pick of ports.
final class LightGunDriverRegistry {
    private var drivers: [LightGunDriver] = []

    func register(_ driver: LightGunDriver) {
        drivers.append(driver)
    }

    var driverCount: Int { drivers.count }

    /// Runs every driver in registration order; each sees the paths already
    /// claimed by earlier drivers, so overlapping VID filters can't double
    /// claim a gun.
    func detectAll() -> [GunDeviceDescriptor] {
        var claimed: Set<String> = []
        var found: [GunDeviceDescriptor] = []
        for driver in drivers {
            let devices = driver.detect(claimedPaths: claimed)
            claimed.formUnion(devices.map(\.serialPath))
            found.append(contentsOf: devices)
        }
        return found
    }

    func driver(typeID: String) -> LightGunDriver? {
        drivers.first { $0.typeID == typeID }
    }

    /// Pins an explicit serial path to a driver by type id, bypassing VID
    /// detection.
    func descriptor(typeID: String, serialPath: String) -> GunDeviceDescriptor? {
        guard driver(typeID: typeID) != nil else { return nil }
        return GunDeviceDescriptor(
            driverTypeID: typeID,
            serialPath: serialPath,
            vendorID: 0,
            productID: 0,
            locationID: 0
        )
    }

    func makeDevice(descriptor: GunDeviceDescriptor) -> LightGunDevice? {
        guard let driver = driver(typeID: descriptor.driverTypeID) else { return nil }
        return driver.makeDevice(descriptor: descriptor, baudRate: driver.baudRate)
    }
}

/// Shared base for serial-protocol drivers: POSIX port at the driver's baud.
/// Does not itself conform to `LightGunDevice`: `perform` is brand-specific,
/// so every concrete device must implement it (checked at compile time) —
/// a subclass can never inherit a trap.
class SerialLightGunDevice {
    let descriptor: GunDeviceDescriptor
    let capabilities: Set<RecoilCapability>
    private let serial: SerialPortWriting
    private let baudRate: Int

    init(descriptor: GunDeviceDescriptor, capabilities: Set<RecoilCapability>, baudRate: Int, serial: SerialPortWriting) {
        self.descriptor = descriptor
        self.capabilities = capabilities
        self.baudRate = baudRate
        self.serial = serial
    }

    func open() throws {
        try serial.open(path: descriptor.serialPath, baud: baudRate)
    }

    /// Subclasses translate actions to bytes and call this.
    func write(_ bytes: [UInt8]) throws {
        try serial.write(bytes)
    }

    func write(_ text: String) throws {
        try write(Array(text.utf8))
    }

    func sendRaw(_ bytes: [UInt8]) throws {
        try serial.write(bytes)
    }

    func close() {
        serial.close()
    }
}
