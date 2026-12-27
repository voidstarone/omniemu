import Foundation

/// A kind of gamepad: what it looks like and what its buttons are called.
/// Layouts are remembered per family, so a player can keep one for each
/// kind of pad they own. Raw values are saved: do not rename them.
enum PadFamily: String, CaseIterable, Codable, Sendable {
    case dualShock4, dualSense
    /// Xbox pads and everything without a model of its own.
    case standard

    /// `SDL_GamepadType` numbers of the families with their own model.
    init(sdlType: Int) {
        switch sdlType {
        case 5: self = .dualShock4
        case 6: self = .dualSense
        default: self = .standard
        }
    }

    var model: ControllerModelDescriptor {
        switch self {
        case .dualShock4: return .dualShock4
        case .dualSense: return .dualSense
        case .standard: return .xboxPad
        }
    }

    /// What this family calls a control, such as "Cross" or "Left Stick up".
    func label(for control: PadControl) -> String {
        for modelControl in model.controls {
            if let input = modelControl.inputs.first(where: { $0.id == control.rawValue }) { return input.label }
        }
        return control.rawValue
    }
}

/// Which physical pad a player chose; survives reconnecting.
struct PadReference: Codable, Equatable, Sendable {
    var vendorID: Int
    var productID: Int
    /// Serial number in one spelling, whatever separators the reporting
    /// library uses; nil when the pad has none.
    var serial: String?
    var family: PadFamily
    var name: String

    static func normalizedSerial(_ serial: String?) -> String? {
        let letters = serial?.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters?.isEmpty == false ? letters : nil
    }

    func isSamePad(as other: PadReference) -> Bool {
        isSameModel(as: other) && serial == other.serial
    }

    func isSameModel(as other: PadReference) -> Bool {
        vendorID == other.vendorID && productID == other.productID
    }
}

/// A joystick as one emulator's own SDL library lists it.
struct ConnectedPad: Codable, Equatable, Sendable {
    /// SDL joystick GUID, 32 hex digits.
    var guid: String
    var name: String
    var serial: String?
    /// `SDL_GamepadType`; 0 for a joystick SDL has no gamepad mapping for.
    var type: Int
    /// The player number SDL suggests; negative when it has none.
    var playerIndex: Int
    var isGamepad: Bool

    /// Bytes 4-5 and 8-9 of the GUID, little-endian.
    var vendorID: Int { guidWord(atByte: 4) }
    var productID: Int { guidWord(atByte: 8) }

    var reference: PadReference {
        PadReference(
            vendorID: vendorID,
            productID: productID,
            serial: PadReference.normalizedSerial(serial),
            family: PadFamily(sdlType: type),
            name: name
        )
    }

    /// One of the MamerGunHID virtual devices.
    var isGun: Bool {
        GunSDLIdentity.slots.contains {
            guid == GunSDLIdentity.stickGuid(slot: $0) || guid == GunSDLIdentity.padGuid(slot: $0)
        }
    }

    private func guidWord(atByte byte: Int) -> Int {
        let digits = Array(guid)
        guard digits.count >= byte * 2 + 4 else { return 0 }
        let low = String(digits[(byte * 2)..<(byte * 2 + 2)])
        let high = String(digits[(byte * 2 + 2)..<(byte * 2 + 4)])
        return Int(high + low, radix: 16) ?? 0
    }
}

extension [ConnectedPad] {
    /// The player number an emulator that numbers pads itself (PCSX2)
    /// gives each entry: SDL's suggestion, else the lowest free number.
    var assignedPlayerIndexes: [Int] {
        var taken: Set<Int> = []
        return map { pad in
            var index = pad.playerIndex
            if index < 0 || taken.contains(index) {
                index = 0
                while taken.contains(index) { index += 1 }
            }
            taken.insert(index)
            return index
        }
    }
}
