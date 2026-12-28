import Foundation

/// Which panel the cabinet bezel mounts. The bezel swaps the 3D panel scene
/// to match; each kind owns its controls and hit regions.
enum CabinetPanelKind: CaseIterable {
    /// D-pad, scroll arrows, and select button.
    case controls
    /// Control selector: the docked controllers from
    /// `ControlChoice.catalog` the user has not hidden in Settings.
    /// Selecting one filters the grid to that controller's games.
    case controlSelector

    var title: String {
        switch self {
        case .controls: return String(localized: "Controls")
        case .controlSelector: return String(localized: "Control Selector")
        }
    }
}
