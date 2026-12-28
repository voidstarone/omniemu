import Foundation

/// Coarse controller buckets derived from raw control types. One game can
/// belong to several buckets (a racer with both a wheel and a gear shift).
enum ControllerKind: String, Codable, CaseIterable, Sendable {
    // The cabinet selector buckets lead the declaration order so the
    // filter facets and Get Info checkboxes list them first.
    case lightGun, fightPad, gamepad, wheel, flightStick
    case joystick, trackball, buttons, keypad, mahjong

    var label: String {
        switch self {
        case .lightGun: return String(localized: "Light Gun")
        case .fightPad: return String(localized: "Fight Stick")
        case .gamepad: return String(localized: "Gamepad")
        case .joystick: return String(localized: "Joystick")
        case .wheel: return String(localized: "Wheel")
        case .flightStick: return String(localized: "Flight Stick")
        case .trackball: return String(localized: "Trackball")
        case .buttons: return String(localized: "Buttons")
        case .keypad: return String(localized: "Keypad")
        case .mahjong: return String(localized: "Mahjong")
        }
    }

    /// Representative raw control type used when a Get Info override stores
    /// controller kinds instead of raw metadata.
    var rawControlType: String {
        switch self {
        case .lightGun: return "lightgun"
        case .fightPad: return "joy8way"
        case .gamepad: return "gamepad"
        case .joystick: return "joy8way"
        case .wheel: return "dial"
        case .flightStick: return "stick"
        case .trackball: return "trackball"
        case .buttons: return "only_buttons"
        case .keypad: return "keypad"
        case .mahjong: return "mahjong"
        }
    }

    private static let joystickTypes: Set<String> = [
        "joy8way", "joy4way", "doublejoy8way", "doublejoy4way",
        // Legacy: caches written before MAME's type/ways split folded back.
        "joy",
    ]
    /// Dial, paddle and positional all read as analog steering in MAME.
    private static let wheelTypes: Set<String> = ["dial", "paddle", "pedal", "positional"]
    /// MAME's analog "stick" (no `ways`; digital sticks are folded into
    /// "joyNway" by the listxml parser): flight and cockpit games.
    private static let flightStickTypes: Set<String> = ["stick"]

    /// Derives the controller buckets a game belongs to. Joystick-based
    /// controls with six or more buttons read as fight pads.
    static func kinds(controls: [String], buttons: Int) -> Set<ControllerKind> {
        let types = Set(controls.map { $0.lowercased() })
        var result: Set<ControllerKind> = []
        if types.contains("lightgun") { result.insert(.lightGun) }
        if types.contains("gamepad") { result.insert(.gamepad) }
        if !types.isDisjoint(with: wheelTypes) { result.insert(.wheel) }
        if !types.isDisjoint(with: flightStickTypes) { result.insert(.flightStick) }
        if types.contains("trackball") { result.insert(.trackball) }
        if types.contains("only_buttons") { result.insert(.buttons) }
        if types.contains("keypad") { result.insert(.keypad) }
        if types.contains("mahjong") || types.contains("hanafuda") { result.insert(.mahjong) }
        if !types.isDisjoint(with: joystickTypes) {
            result.insert(buttons >= 6 ? .fightPad : .joystick)
        }
        return result
    }
}
