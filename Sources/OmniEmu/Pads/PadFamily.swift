import Foundation
import GunCalibrationLib
import GunIdentity
import PlayerControl

/// A kind of gamepad: what it looks like and what its buttons are called.
/// Layouts are remembered per family, so a player can keep one for each
/// kind of pad they own. Raw values are saved: do not rename them.
enum PadFamily: String, CaseIterable, Codable, Sendable {
    case dualShock4, dualSense
    /// Xbox pads and everything without a model of its own.
    case standard
    /// By place: A is the lowest of the four, B left of it, X right of it and
    /// Y above; Z is the right shoulder.
    case gameCube

    /// `SDL_GamepadType` numbers of the families with their own model.
    init(sdlType: Int) {
        switch sdlType {
        case 5: self = .dualShock4
        case 6: self = .dualSense
        case 11: self = .gameCube
        default: self = .standard
        }
    }

    var sdlType: Int {
        switch self {
        case .standard: return 1
        case .dualShock4: return 5
        case .dualSense: return 6
        case .gameCube: return 11
        }
    }

    /// Controls most pads have and this kind does without.
    var missing: Set<PadControl> {
        self == .gameCube ? [.leftShoulder, .select, .leftStickPress, .rightStickPress] : []
    }

    var model: ControllerModelDescriptor {
        switch self {
        case .dualShock4: return .dualShock4
        case .dualSense: return .dualSense
        case .standard: return .xboxPad
        case .gameCube: return .gameCubePad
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
    /// True for a device without a gamepad's layout, such as a wheel; left
    /// out for gamepads, as in files written before there were others.
    var joystickOnly: Bool?
    /// True for the mouse; left out for everything else.
    var mouseOnly: Bool?
    /// True for the keyboard; left out for everything else.
    var keyboardOnly: Bool?
    /// Which keyboard; nil for all that nobody has to themselves.
    var keyboardID: KeyboardID?

    static func normalizedSerial(_ serial: String?) -> String? {
        let letters = serial?.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters?.isEmpty == false ? letters : nil
    }

    func isSamePad(as other: PadReference) -> Bool {
        isSameModel(as: other) && serial == other.serial
    }

    func isSameModel(as other: PadReference) -> Bool {
        vendorID == other.vendorID && productID == other.productID && isMouse == other.isMouse
            && isKeyboard == other.isKeyboard && (keyboardID == nil) == (other.keyboardID == nil)
    }
}

/// How many inputs a joystick has, and a gamepad's controls among them in
/// SDL's mapping format.
struct JoystickShape: Codable, Equatable, Sendable {
    var axisCount: Int
    var buttonCount: Int
    var hatCount: Int
    var mapping: String?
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
    /// The pad as a plain joystick, for emulators that address it so.
    var joystick: JoystickShape?
    /// True for the Mac's pointer, which is no joystick at all.
    var isMouse: Bool?
    /// True for the Mac's keyboard.
    var isKeyboard: Bool?
    /// Which keyboard; nil for all as one.
    var keyboardID: KeyboardID?

    /// Bytes 4-5 and 8-9 of the GUID, little-endian.
    var vendorID: Int { guidWord(atByte: 4) }
    var productID: Int { guidWord(atByte: 8) }

    var reference: PadReference {
        PadReference(
            vendorID: vendorID,
            productID: productID,
            serial: PadReference.normalizedSerial(serial),
            family: PadFamily(sdlType: type),
            name: name,
            joystickOnly: (isGamepad && !isWiiRemote) || isMouse == true || isKeyboard == true ? nil : true,
            mouseOnly: isMouse,
            keyboardOnly: isKeyboard,
            keyboardID: keyboardID
        )
    }

    /// Something a player can play with: a gamepad, the mouse, the keyboard, or any other
    /// joystick with inputs. Guns are set up elsewhere.
    var isPlayable: Bool {
        !isGun && (isGamepad || isMouse == true || isKeyboard == true || joystick.map { $0.axisCount + $0.buttonCount > 0 } == true)
    }

    /// A gun, or one of the OmniEmuGunHID virtual devices.
    var isGun: Bool {
        isGunModel || GunSDLIdentity.slots.contains {
            guid == GunSDLIdentity.stickGuid(slot: $0) || guid == GunSDLIdentity.padGuid(slot: $0)
        }
    }

    private var isGunModel: Bool {
        vendorID == Int(PhysicalGunIdentity.vendorID)
            && GunModel.seizedPIDs.union(GunModel.virtualPIDs).contains(Int32(productID))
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
