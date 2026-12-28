import Foundation

/// A button on a gun's virtual stick/pad, named by where it sits in the
/// SDL gamepad layout `GunGamepadMapping` pins (a:b0, b:b1, x:b2, y:b3,
/// back:b4, start:b5, leftshoulder:b6, dpup:b8, dpdown:b9, dpright:b10,
/// dpleft:b11). Emulators that bind raw joystick buttons (DuckStation)
/// use `rawButton`; ones that bind the SDL gamepad layout (PCSX2) use
/// `sdlGamepadName`.
enum GunPadButton: CaseIterable, Sendable {
    case faceSouth
    case faceEast
    case faceWest
    case faceNorth
    case back
    case start
    case leftShoulder
    case dpadUp
    case dpadDown
    case dpadLeft
    case dpadRight

    /// The same button in a gamepad's terms, as layouts save it.
    var control: PadControl {
        switch self {
        case .faceSouth: return .south
        case .faceEast: return .east
        case .faceWest: return .west
        case .faceNorth: return .north
        case .back: return .select
        case .start: return .start
        case .leftShoulder: return .leftShoulder
        case .dpadUp: return .dpadUp
        case .dpadDown: return .dpadDown
        case .dpadLeft: return .dpadLeft
        case .dpadRight: return .dpadRight
        }
    }

    /// Nil for controls the guns do not have.
    init?(_ control: PadControl) {
        guard let button = Self.allCases.first(where: { $0.control == control }) else { return nil }
        self = button
    }

    /// What the button is on an RS3 Reaper.
    var label: String {
        switch self {
        case .faceSouth: return String(localized: "Trigger")
        case .faceEast: return String(localized: "Side button")
        case .faceWest: return String(localized: "Magazine")
        case .faceNorth: return String(localized: "Front Barrel")
        case .back: return String(localized: "Rear Barrel")
        case .start: return String(localized: "Aux Key")
        case .leftShoulder: return String(localized: "D-pad press")
        case .dpadUp: return String(localized: "D-pad up")
        case .dpadDown: return String(localized: "D-pad down")
        case .dpadLeft: return String(localized: "D-pad left")
        case .dpadRight: return String(localized: "D-pad right")
        }
    }

    /// Raw HID button index on the device.
    var rawButton: Int {
        switch self {
        case .faceSouth: return 0
        case .faceEast: return 1
        case .faceWest: return 2
        case .faceNorth: return 3
        case .back: return 4
        case .start: return 5
        case .leftShoulder: return 6
        case .dpadUp: return 8
        case .dpadDown: return 9
        case .dpadRight: return 10
        case .dpadLeft: return 11
        }
    }

    /// Input name in the SDL gamepad layout.
    var sdlGamepadName: String {
        switch self {
        case .faceSouth: return "FaceSouth"
        case .faceEast: return "FaceEast"
        case .faceWest: return "FaceWest"
        case .faceNorth: return "FaceNorth"
        case .back: return "Back"
        case .start: return "Start"
        case .leftShoulder: return "LeftShoulder"
        case .dpadUp: return "DPadUp"
        case .dpadDown: return "DPadDown"
        case .dpadLeft: return "DPadLeft"
        case .dpadRight: return "DPadRight"
        }
    }
}

/// The absolute aim axes: raw axes 0/1, the left stick in the SDL layout.
enum GunPadAimAxis: Sendable {
    case x
    case y

    var rawAxis: Int {
        switch self {
        case .x: return 0
        case .y: return 1
        }
    }

    var sdlGamepadName: String {
        switch self {
        case .x: return "LeftX"
        case .y: return "LeftY"
        }
    }
}

/// GunCon / GunCon2 binding data shared by the DuckStation and PCSX2
/// writers. Both emulators descend from the same controller code, so the
/// aim bindings carry the same names: `Relative*` half-axes that are
/// absolute despite the name (`(axis + 1) / 2` of the window). Button
/// tables stay with each writer: the two emulators deliberately assign
/// A/B differently.
enum GunConBindings {
    /// One aim half-axis binding: the emulator's binding name and the
    /// signed half of the axis that drives it.
    struct AimHalfAxis: Sendable {
        let name: String
        /// "-" or "+": which half of the axis.
        let sign: String
        let axis: GunPadAimAxis
    }

    /// In the order both writers emit them.
    static let aim: [AimHalfAxis] = [
        AimHalfAxis(name: "RelativeLeft", sign: "-", axis: .x),
        AimHalfAxis(name: "RelativeRight", sign: "+", axis: .x),
        AimHalfAxis(name: "RelativeUp", sign: "-", axis: .y),
        AimHalfAxis(name: "RelativeDown", sign: "+", axis: .y),
    ]
}
