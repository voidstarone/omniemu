import Foundation

/// Decides what the cabinet toggle does. Pure so the first-run calibration
/// guard is testable without windows.
enum CabinetEntryPolicy {
    enum ToggleAction: Equatable {
        /// Flip cabinet mode (enter when inactive, leave when active).
        case toggle
        /// Run the aim-calibration overlay first, then enter.
        case calibrateThenEnter
    }

    /// Without saved aim calibration the guns cannot cover the screen
    /// edges, so entering runs the calibration overlay first. Leaving never
    /// calibrates, and `skippingCalibration` (the overlay was dismissed with
    /// Esc) enters directly instead of looping back to the overlay.
    static func toggleAction(
        cabinetActive: Bool,
        hasAimCalibration: Bool,
        skippingCalibration: Bool
    ) -> ToggleAction {
        if cabinetActive || hasAimCalibration || skippingCalibration {
            return .toggle
        }
        return .calibrateThenEnter
    }
}
