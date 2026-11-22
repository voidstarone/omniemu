import Foundation

/// Which panel the cabinet bezel mounts. The bezel swaps the 3D panel scene
/// to match; each kind owns its controls and hit regions.
enum CabinetPanelKind: CaseIterable {
    /// D-pad, scroll arrows, and select button.
    case controls
    /// Control selector: light gun, fight stick, and gamepad docked in
    /// deck slots. Selecting one filters the grid to that controller's
    /// games.
    case controlSelector

    var title: String {
        switch self {
        case .controls: return "Controls"
        case .controlSelector: return "Control Selector"
        }
    }
}

/// One docked controller in the control-selector panel. Selecting it
/// filters the grid; selecting it again clears the filter. Mutually
/// exclusive — mounting one deselects the others.
enum ControlChoice: CaseIterable {
    case lightGun, fightStick, gamepad

    var title: String {
        switch self {
        case .lightGun: return "Light Gun"
        case .fightStick: return "Fight Stick"
        case .gamepad: return "Gamepad"
        }
    }

    /// Marquee flash text shown when the choice restricts the grid.
    var filterMarquee: String {
        "\(title.lowercased()) games"
    }

    /// The filter kind this choice selects. Light Gun uses the dedicated
    /// `lightGunOnly` flag instead, so curated console light-gun titles
    /// (which carry no raw control strings) join the arcade gun games.
    var controllerKind: ControllerKind? {
        switch self {
        case .lightGun: return nil
        case .fightStick: return .fightPad
        case .gamepad: return .gamepad
        }
    }
}
