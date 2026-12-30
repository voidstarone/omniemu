import Foundation
import IOKit.hid
import LibretroPlayerLib
import PlayerControl

/// The connected driving wheels, as gamepads. Read over HID: macOS's own way
/// lets one program at a time have a wheel, and linked boards are two.
@MainActor
final class WheelInput: GamepadReading, ForceFeeling {
    /// Passed to the HID callback, so it is a class of its own.
    private final class Wheel {
        let device: IOHIDDevice
        let name: String
        let id: GamepadID
        let motor: ExpiringForces?
        var state: DrivingWheel

        init(device: IOHIDDevice, name: String, id: GamepadID, model: WheelModel) {
            (self.device, self.name, self.id) = (device, name, id)
            state = DrivingWheel(model: model)
            motor = model.takesLogitechForces ? ExpiringForces(output: LogitechWheelMotor(device: device)) : nil
        }
    }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var wheels: [Wheel] = []
    private var hasChanged = true

    init() {
        let usages = [
            (kHIDPage_GenericDesktop, kHIDUsage_GD_Joystick), (kHIDPage_GenericDesktop, kHIDUsage_GD_GamePad),
            (kHIDPage_GenericDesktop, kHIDUsage_GD_MultiAxisController), (kHIDPage_Simulation, kHIDUsage_Sim_AutomobileSimulationDevice),
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, usages.map {
            [kIOHIDDeviceUsagePageKey: $0.0, kIOHIDDeviceUsageKey: $0.1]
        } as CFArray)
        let changed: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            // Scheduled on the main run loop below.
            MainActor.assumeIsolated { Unmanaged<WheelInput>.fromOpaque(context).takeUnretainedValue().hasChanged = true }
        }
        // Lives as long as the process, so the callbacks cannot outlive it.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, changed, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, changed, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    var connected: [PlayerDevices.Gamepad] { wheels.map { PlayerDevices.Gamepad(id: $0.id, name: $0.name) } }

    func refresh() -> Bool {
        guard hasChanged else { return false }
        hasChanged = false
        let present = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let gone = wheels.filter { !present.contains($0.device) }
        for wheel in gone { close(wheel) }
        wheels.removeAll { wheel in gone.contains { $0 === wheel } }
        // By where they are plugged in, so that both boards number them alike.
        let new = present.filter { device in !wheels.contains { $0.device == device } }
            .sorted { Self.number(kIOHIDLocationIDKey, of: $0) < Self.number(kIOHIDLocationIDKey, of: $1) }
            .compactMap(open)
        return !gone.isEmpty || !new.isEmpty
    }

    func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
        wheels.first { $0.id == id }?.state.nextInput(steersDpad: sticksAreDpad)
    }

    func feel(_ forces: WheelForces, on id: GamepadID) { wheels.first { $0.id == id }?.motor?.feel(forces) }

    func stopForces() { wheels.forEach { $0.motor?.stop() } }

    /// Nil for a device that is no wheel, or cannot be read.
    private func open(_ device: IOHIDDevice) -> Wheel? {
        let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
        let steering = [kIOHIDElementUsagePageKey: kHIDPage_Simulation, kIOHIDElementUsageKey: kHIDUsage_Sim_Steering]
        let steers = (IOHIDDeviceCopyMatchingElements(device, steering as CFDictionary, 0) as? [IOHIDElement])?.isEmpty == false
        guard let model = WheelModel(
            vendorID: Self.number(kIOHIDVendorIDKey, of: device), productID: Self.number(kIOHIDProductIDKey, of: device),
            release: Self.number(kIOHIDVersionNumberKey, of: device), name: name, steers: steers
        ) else { return nil }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            NSLog("OmniEmuPlayer: cannot read the wheel %@: 0x%08x", name, result)
            return nil
        }
        let number = (1...).first { number in !wheels.contains { $0.id.number == number } } ?? 1
        let wheel = Wheel(
            device: device, name: name.isEmpty ? String(localized: "Driving Wheel") : name,
            id: GamepadID(kind: GamepadID.wheelKind, number: number), model: model
        )
        IOHIDDeviceRegisterInputValueCallback(device, { context, _, _, value in
            guard let context else { return }
            MainActor.assumeIsolated { WheelInput.take(value, for: Unmanaged<Wheel>.fromOpaque(context).takeUnretainedValue()) }
        }, Unmanaged.passUnretained(wheel).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        takeCurrent(of: wheel)
        wheels.append(wheel)
        return wheel
    }

    /// Only changes are reported, and the shifter may be in a gear already.
    private func takeCurrent(of wheel: Wheel) {
        let elements = IOHIDDeviceCopyMatchingElements(wheel.device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] ?? []
        let inputs = [kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button, kIOHIDElementTypeInput_Axis]
        for element in elements where inputs.contains(IOHIDElementGetType(element)) && Self.input(of: element) != nil {
            var value = Unmanaged<IOHIDValue>.passUnretained(IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, element, 0, 0))
            guard IOHIDDeviceGetValue(wheel.device, element, &value) == kIOReturnSuccess else { continue }
            let current = value.takeUnretainedValue()
            // Without a time it has not been reported yet.
            if IOHIDValueGetTimeStamp(current) != 0 { Self.take(current, for: wheel) }
        }
    }

    /// Before the wheel is let go of, which the callback points to.
    private func close(_ wheel: Wheel) {
        wheel.motor?.stop()
        IOHIDDeviceRegisterInputValueCallback(wheel.device, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(wheel.device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(wheel.device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private static func take(_ value: IOHIDValue, for wheel: Wheel) {
        let element = IOHIDValueGetElement(value)
        // Makers' own reports can be of any length.
        guard IOHIDValueGetLength(value) <= MemoryLayout<CFIndex>.size, let input = input(of: element) else { return }
        let low = IOHIDElementGetLogicalMin(element), high = IOHIDElementGetLogicalMax(element)
        guard low <= high else { return }
        wheel.state.take(IOHIDValueGetIntegerValue(value), of: input, range: low ... high)
    }

    private static func input(of element: IOHIDElement) -> WheelElement? {
        let usage = IOHIDElementGetUsage(element)
        switch Int(IOHIDElementGetUsagePage(element)) {
        case kHIDPage_Button: return usage > 0 ? .button(Int(usage) - 1) : nil
        case kHIDPage_GenericDesktop where Int(usage) == kHIDUsage_GD_Hatswitch: return .hat
        case kHIDPage_GenericDesktop: return .axis(usage)
        case kHIDPage_Simulation: return .vehicleAxis(usage)
        default: return nil
        }
    }

    private static func number(_ key: String, of device: IOHIDDevice) -> Int {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue ?? 0
    }
}

/// Several kinds of device as one, in the order players get them in.
@MainActor
final class JoinedGamepads: GamepadReading, ForceFeeling {
    private let readers: [GamepadReading & ForceFeeling]

    init(_ readers: [GamepadReading & ForceFeeling]) { self.readers = readers }

    var connected: [PlayerDevices.Gamepad] { readers.flatMap(\.connected) }

    func refresh() -> Bool {
        // Every one of them has to look.
        readers.map { $0.refresh() }.contains(true)
    }

    func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
        readers.lazy.compactMap { $0.input(of: id, layout: layout, sticksAreDpad: sticksAreDpad) }.first
    }

    func feel(_ forces: WheelForces, on id: GamepadID) { readers.forEach { $0.feel(forces, on: id) } }

    func stopForces() { readers.forEach { $0.stopForces() } }
}
