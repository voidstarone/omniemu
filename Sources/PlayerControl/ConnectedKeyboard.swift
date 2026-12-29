import IOKit.hid

/// A keyboard that can be given to a player.
public struct ConnectedKeyboard: Codable, Equatable, Sendable {
    public var id: KeyboardID
    /// No other has the same.
    public var name: ComputerKeyboard

    public init(id: KeyboardID, name: ComputerKeyboard) {
        self.id = id
        self.name = name
    }

    /// The keyboards among everything connected, each once, however many
    /// devices it registers as. The Mac's own comes first and those that also
    /// point last, as these are mostly mice with extra buttons.
    public static func all(among devices: [ComputerKeyboard.Candidate]) -> [ConnectedKeyboard] {
        func points(_ keyboard: ComputerKeyboard.Candidate) -> Bool {
            devices.contains { !$0.isKeyboard && $0.vendorID == keyboard.vendorID && $0.productID == keyboard.productID }
        }
        var found: [(id: KeyboardID, name: String, rank: Int)] = []
        for device in devices where device.isKeyboard && !device.isVirtual && !found.contains(where: { $0.id == device.id }) {
            found.append((device.id, device.name ?? "", device.isBuiltIn ? 0 : points(device) ? 2 : 1))
        }
        found = found.filter { $0.id == .builtIn || !$0.name.isEmpty }
            .sorted { ($0.rank, $0.name, $0.id.text) < ($1.rank, $1.name, $1.id.text) }
        return found.map { keyboard in
            guard keyboard.id != .builtIn else { return ConnectedKeyboard(id: .builtIn, name: .builtIn) }
            let same = found.filter { $0.id != .builtIn && $0.name == keyboard.name }
            let place = same.firstIndex { $0.id == keyboard.id } ?? 0
            return ConnectedKeyboard(
                id: keyboard.id, name: .external(same.count > 1 ? "\(keyboard.name) \(place + 1)" : keyboard.name)
            )
        }
    }
}

extension ComputerKeyboard.Candidate {
    public var unit: HardwareUnit {
        HardwareUnit(vendorID: vendorID, productID: productID, locationID: locationID, serial: serial)
    }

    /// As a keyboard.
    public var id: KeyboardID { isBuiltIn ? .builtIn : .external(unit) }

    /// Goes by what the device says of itself. It need not be open, for which
    /// macOS would ask the user's permission.
    public init(_ device: IOHIDDevice) {
        func property<Value>(_ key: String) -> Value? { IOHIDDeviceGetProperty(device, key as CFString) as? Value }
        self.init(
            name: property(kIOHIDProductKey), isBuiltIn: property(kIOHIDBuiltInKey) ?? false,
            isKeyboard: property(kIOHIDPrimaryUsageKey) == kHIDUsage_GD_Keyboard,
            vendorID: property(kIOHIDVendorIDKey) ?? 0, productID: property(kIOHIDProductIDKey) ?? 0,
            locationID: property(kIOHIDLocationIDKey) ?? 0, serial: property(kIOHIDSerialNumberKey),
            isVirtual: property(kIOHIDTransportKey) == "Virtual",
            isMouse: property(kIOHIDPrimaryUsageKey) == kHIDUsage_GD_Mouse
        )
    }

    /// Matches keyboards and mice, and what may be a part of the same device.
    public static var matching: CFArray {
        [kHIDUsage_GD_Keyboard, kHIDUsage_GD_Mouse, kHIDUsage_GD_Joystick, kHIDUsage_GD_GamePad].map {
            [kIOHIDPrimaryUsagePageKey: kHIDPage_GenericDesktop, kIOHIDPrimaryUsageKey: $0]
        } as CFArray
    }
}
