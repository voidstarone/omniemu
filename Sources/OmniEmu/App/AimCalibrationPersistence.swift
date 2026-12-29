import Foundation

/// Folds a finished aim calibration into the config and persists it. Pure
/// apart from the injected `save`, so the failure path is testable.
enum AimCalibrationPersistence {
    struct Outcome {
        /// The config carrying the new calibration, saved or not.
        let config: AppConfig
        /// Why persisting failed; nil when the config was saved.
        let saveError: Error?
        /// Log line that reports what actually happened.
        let logMessage: String
    }

    static func store(
        _ calibration: [Int: GunCalibrationConfig],
        in config: AppConfig,
        save: (AppConfig) throws -> Void
    ) -> Outcome {
        var updated = config
        updated.gunCalibration = calibration
        let summary = calibration
            .sorted { $0.key < $1.key }
            .map { "slot \($0.key): x \($0.value.xMin)...\($0.value.xMax), y \($0.value.yMin)...\($0.value.yMax)" }
            .joined(separator: "; ")
        do {
            try save(updated)
            return Outcome(
                config: updated,
                saveError: nil,
                logMessage: "OmniEmu: gun aim calibration saved (\(summary))"
            )
        } catch {
            return Outcome(
                config: updated,
                saveError: error,
                logMessage: "OmniEmu: failed to save gun aim calibration (\(error.localizedDescription)); applied for this session only (\(summary))"
            )
        }
    }
}
