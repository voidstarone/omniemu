import Foundation

/// Coarse controller buckets derived from raw control types. One game can
/// belong to several buckets (a racer with both a wheel and a gear shift).
enum ControllerKind: String, Codable, CaseIterable, Sendable {
    case lightGun, wheel, fightPad, joystick, trackball, buttons, keypad, mahjong

    var label: String {
        switch self {
        case .lightGun: return "Light Gun"
        case .wheel: return "Wheel"
        case .fightPad: return "Fight Pad"
        case .joystick: return "Joystick"
        case .trackball: return "Trackball"
        case .buttons: return "Buttons"
        case .keypad: return "Keypad"
        case .mahjong: return "Mahjong"
        }
    }

    /// Representative raw control type used when a Get Info override stores
    /// controller kinds instead of raw metadata.
    var rawControlType: String {
        switch self {
        case .lightGun: return "lightgun"
        case .wheel: return "dial"
        case .fightPad: return "joy8way"
        case .joystick: return "joy8way"
        case .trackball: return "trackball"
        case .buttons: return "only_buttons"
        case .keypad: return "keypad"
        case .mahjong: return "mahjong"
        }
    }

    private static let joystickTypes: Set<String> = [
        "joy8way", "joy4way", "doublejoy8way", "doublejoy4way", "stick",
    ]
    /// Dial, paddle and positional all read as analog steering in MAME.
    private static let wheelTypes: Set<String> = ["dial", "paddle", "pedal", "positional"]

    /// Derives the controller buckets a game belongs to. Joystick-based
    /// controls with six or more buttons read as fight pads.
    static func kinds(controls: [String], buttons: Int) -> Set<ControllerKind> {
        let types = Set(controls.map { $0.lowercased() })
        var result: Set<ControllerKind> = []
        if types.contains("lightgun") { result.insert(.lightGun) }
        if !types.isDisjoint(with: wheelTypes) { result.insert(.wheel) }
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
