import Foundation

/// Folds the Preferences draft into the saved config. AppKit-free so the
/// mapping is unit tested without a window.
enum PreferencesConfigBuilder {
    /// The values the Preferences tabs edit: one typed draft per tab.
    struct Draft {
        /// Nil keeps the saved platforms.
        var platforms: [PlatformConfig]?
        var emulators: [EmulatorConfig]
        var directories: DirectoriesDraft
        var features: FeaturesDraft
        var controllers: ControllersDraft
        var cabinet = CabinetDraft()
        var metadataSources = MetadataAgentSettings()
        /// Emulator id by console key; nil leaves the saved picks.
        var consoleEmulators: [String: String]?
    }

    /// Starts from the saved config and overwrites only what the window
    /// edits, so settings owned elsewhere (aim calibration, setup state,
    /// thumbnail systems, any future field) survive Apply & Save.
    static func build(saved: AppConfig, draft: Draft) throws -> AppConfig {
        let directories = draft.directories
        let features = draft.features
        let controllers = draft.controllers
        guard !directories.supportPath.isEmpty else {
            throw PreferencesModel.ValidationError(message: "Support directory cannot be empty.")
        }
        guard !directories.cachePath.isEmpty else {
            throw PreferencesModel.ValidationError(message: "Cache directory cannot be empty.")
        }

        var config = saved
        config.paths = AppPaths(
            supportDirectory: URL(fileURLWithPath: directories.supportPath, isDirectory: true),
            cacheDirectory: URL(fileURLWithPath: directories.cachePath, isDirectory: true)
        )
        config.recoil = try PreferencesModel.recoilConfig(
            enabled: features.recoilEnabled,
            host: features.recoilHost,
            portText: features.recoilPort,
            existing: saved.recoil
        )
        config.sindenBorder = try PreferencesModel.sindenBorderConfig(
            enabled: features.sindenEnabled,
            thicknessText: features.sindenThickness,
            existing: saved.sindenBorder
        )
        // The Controllers tab owns the light gun rows, the Features tab
        // the fight stick and gamepad rows.
        config.mameMappings = try PreferencesModel.mameMappingsConfig(
            draft: controllers.mameMappings.merging(features.mameMappings),
            existing: saved.mameMappings
        )
        config.cabinetScreenIndex = try PreferencesModel.cabinetScreenIndex(features.cabinetScreen)

        // Removed emulators join the disabled list so auto-detection does
        // not resurrect them on the next launch.
        let draftIDs = Set(draft.emulators.map(\.id))
        config.disabledEmulatorIDs = Set(saved.disabledEmulatorIDs)
            .union(saved.emulators.map(\.id).filter { !draftIDs.contains($0) })
            .sorted()
        config.emulators = draft.emulators.map { PreferencesModel.normalizedEmulator($0) }
        config.platforms = (draft.platforms ?? saved.platforms).map { PreferencesModel.normalizedPlatform($0) }

        config.downloadArtwork = features.downloadArtwork
        config.pinSystemCursor = features.pinSystemCursor
        config.gunDaemonEnabled = features.gunDaemonEnabled
        config.gunCursorEnabled = features.gunCursorEnabled
        config.gameTileCaptions = features.gameTileCaptions
        config.reaperBindings = controllers.reaperBindings
        if let ports = controllers.mamePorts {
            config.mamePortOverrides = try ports.overrides()
        }
        config.hiddenControlChoiceIDs = draft.cabinet.hiddenControlChoiceIDs
        config.metadataAgents = draft.metadataSources
        config.consoleEmulators = draft.consoleEmulators ?? saved.consoleEmulators
        // Legacy mouse indices were migrated into `mameMappings` on load;
        // the window has always dropped the stale copy on save.
        config.gunMAME = nil
        return config
    }
}
