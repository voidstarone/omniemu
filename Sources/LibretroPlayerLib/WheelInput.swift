import Foundation
import HIDAccess
import IOKit.hid
import PlayerControl

/// The connected driving wheels, as gamepads. Read over HID: macOS's own way
/// lets one program at a time have a wheel, and linked boards are two. Lives as
/// long as the process.
@MainActor
public final class WheelInput: GamepadReading, ForceFeeling {
    private final class Wheel {
        let device: HIDDevice
        let name: String
        let id: GamepadID
        let motor: ExpiringForces?
        var state: DrivingWheel

        init(device: HIDDevice, name: String, id: GamepadID, model: WheelModel, motor: ExpiringForces?) {
            (self.device, self.name, self.id, self.motor) = (device, name, id, motor)
            state = DrivingWheel(model: model)
        }
    }

    private let access: HIDDeviceAccessing
    private let log: @Sendable (String) -> Void
    private var wheels: [Wheel] = []
    private var hasChanged = true

    /// Everything a wheel may call itself.
    public static let matches: [HIDDeviceMatch] = [
        .usage(kHIDUsage_GD_Joystick), .usage(kHIDUsage_GD_GamePad), .usage(kHIDUsage_GD_MultiAxisController),
        .usageOnPage(kHIDPage_Simulation, usage: kHIDUsage_Sim_AutomobileSimulationDevice),
    ]

    /// - Parameter access: to `matches`.
    public init(access: HIDDeviceAccessing, log: @escaping @Sendable (String) -> Void) {
        self.access = access
        self.log = log
        access.onAttach = { [weak self] _ in self?.hasChanged = true }
        access.onDetach = { [weak self] _ in self?.hasChanged = true }
        access.start()
    }

    public var connected: [PlayerDevices.Gamepad] { wheels.map { PlayerDevices.Gamepad(id: $0.id, name: $0.name) } }

    public func refresh() -> Bool {
        guard hasChanged else { return false }
        hasChanged = false
        let present = access.devices
        let gone = wheels.filter { wheel in !present.contains { $0 === wheel.device } }
        for wheel in gone { close(wheel) }
        wheels.removeAll { wheel in gone.contains { $0 === wheel } }
        // By where they are plugged in, so that both boards number them alike.
        let new = present.filter { device in !wheels.contains { $0.device === device } }
            .sorted { $0.info.locationID < $1.info.locationID }
            .compactMap(open)
        return !gone.isEmpty || !new.isEmpty
    }

    public func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
        wheels.first { $0.id == id }?.state.nextInput(steersDpad: sticksAreDpad)
    }

    public func feel(_ forces: WheelForces, on id: GamepadID) { wheels.first { $0.id == id }?.motor?.feel(forces) }

    public func stopForces() { wheels.forEach { $0.motor?.stop() } }

    /// Nil for a device that is no wheel, or cannot be read.
    private func open(_ device: HIDDevice) -> Wheel? {
        let info = device.info, name = info.name ?? "", elements = device.elements
        let steers = elements.contains { $0.usagePage == UInt32(kHIDPage_Simulation) && $0.usage == UInt32(kHIDUsage_Sim_Steering) }
        guard let model = WheelModel(
            vendorID: info.vendorID, productID: info.productID, release: info.version, name: name, steers: steers
        ) else { return nil }
        let number = (1...).first { number in !wheels.contains { $0.id.number == number } } ?? 1
        let wheel = Wheel(
            device: device, name: name.isEmpty ? String(localized: "Driving Wheel") : name,
            id: GamepadID(kind: GamepadID.wheelKind, number: number), model: model,
            motor: model.takesLogitechForces ? ExpiringForces(output: LogitechWheelMotor(output: device.output, log: log)) : nil
        )
        do {
            try device.open { [weak wheel] in
                if let wheel { Self.take($0, for: wheel) }
            }
        } catch {
            log("OmniEmuPlayer: cannot read the wheel \(name): 0x\(String(UInt32(bitPattern: error.status), radix: 16))")
            return nil
        }
        // Only changes are reported, and the shifter may be in a gear already.
        let inputs = elements.filter { $0.kind == .input && Self.input(of: $0) != nil }
        for value in device.currentValues(of: inputs) { Self.take(value, for: wheel) }
        wheels.append(wheel)
        return wheel
    }

    private func close(_ wheel: Wheel) {
        wheel.motor?.stop()
        wheel.device.close()
    }

    private static func take(_ value: HIDInputValue, for wheel: Wheel) {
        let low = value.element.logicalMin, high = value.element.logicalMax
        guard low <= high, let input = input(of: value.element) else { return }
        wheel.state.take(value.value, of: input, range: low ... high)
    }

    private static func input(of element: HIDElementDescription) -> WheelElement? {
        let usage = element.usage
        switch Int(element.usagePage) {
        case kHIDPage_Button: return usage > 0 ? .button(Int(usage) - 1) : nil
        case kHIDPage_GenericDesktop where Int(usage) == kHIDUsage_GD_Hatswitch: return .hat
        case kHIDPage_GenericDesktop: return .axis(usage)
        case kHIDPage_Simulation: return .vehicleAxis(usage)
        default: return nil
        }
    }
}

/// The motor of a Logitech wheel. Used from one queue at a time.
final class LogitechWheelMotor: ForceOutput, @unchecked Sendable {
    private let output: HIDOutputSending
    private let log: @Sendable (String) -> Void
    private var commands = LogitechForceCommands()
    private var hasFailed = false

    init(output: HIDOutputSending, log: @escaping @Sendable (String) -> Void) {
        self.output = output
        self.log = log
    }

    func apply(_ forces: WheelForces) {
        for command in commands.commands(for: forces) {
            let result = output.send(command, report: 0)
            if result != kIOReturnSuccess, !hasFailed {
                hasFailed = true
                log("OmniEmuPlayer: the wheel does not take forces: 0x\(String(UInt32(bitPattern: result), radix: 16))")
            }
        }
    }
}
