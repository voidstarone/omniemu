import Foundation

/// Decides what the cabinet toggle does. Pure so the first-run calibration
/// guard is testable without windows.
enum CabinetEntryPolicy {
    enum ToggleAction: Equatable {
        /// Cabinet mode is turned off: nothing to enter.
        case stay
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
        isOffered: Bool,
        cabinetActive: Bool,
        needsAimCalibration: Bool,
        skippingCalibration: Bool
    ) -> ToggleAction {
        guard isOffered || cabinetActive else { return .stay }
        if cabinetActive || !needsAimCalibration || skippingCalibration {
            return .toggle
        }
        return .calibrateThenEnter
    }

    /// Whether OmniEmu starts in cabinet mode, where it was quit from.
    static func opensAtLaunch(isOffered: Bool, wasActive: Bool) -> Bool {
        isOffered && wasActive
    }
}
