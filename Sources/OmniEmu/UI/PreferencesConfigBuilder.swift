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
        /// Nil keeps the saved appearance.
        var appearance: AppearanceDraft?
        var cabinet = CabinetDraft()
        var metadataSources = MetadataAgentSettings()
        /// Emulator id by console key; nil leaves the saved picks.
        var consoleEmulators: [String: String]?
    }

    struct Result {
        var config: AppConfig
        /// What could not be taken over, worded for the user. Those
        /// settings keep their saved value; the others apply.
        var problems: [String] = []
    }

    /// Starts from the saved config and overwrites only what the window
    /// edits, so settings owned elsewhere (aim calibration, setup state,
    /// thumbnail systems, any future field) survive.
    static func build(
        saved: AppConfig,
        draft: Draft,
        directoryExists: (String) -> Bool
    ) -> Result {
        let features = draft.features
        var config = saved
        var problems: [String] = []
        func take<Value>(_ setting: WritableKeyPath<AppConfig, Value>, _ value: () throws -> Value) {
            do {
                config[keyPath: setting] = try value()
            } catch {
                problems.append(error.localizedDescription)
            }
        }

        take(\.paths.supportDirectory) {
            try directory(.support, draft.directories.supportPath, saved: saved.paths.supportDirectory, exists: directoryExists)
        }
        take(\.paths.cacheDirectory) {
            try directory(.cache, draft.directories.cachePath, saved: saved.paths.cacheDirectory, exists: directoryExists)
        }
        take(\.recoil) {
            try PreferencesModel.recoilConfig(
                enabled: features.recoilEnabled,
                host: features.recoilHost,
                portText: features.recoilPort,
                existing: saved.recoil
            )
        }
        take(\.sindenBorder) {
            try PreferencesModel.sindenBorderConfig(
                enabled: features.sindenEnabled,
                thicknessText: features.sindenThickness,
                existing: saved.sindenBorder
            )
        }
        take(\.mameMappings) {
            try PreferencesModel.mameMappingsConfig(draft: features.mameMappings, existing: saved.mameMappings)
        }
        take(\.cabinetScreenIndex) { try PreferencesModel.cabinetScreenIndex(features.cabinetScreen) }
        take(\.coinPrice) { try PreferencesModel.coinPrice(features.coinPrice, currency: features.coinCurrency) }
        if let ports = features.mamePorts {
            take(\.mamePortOverrides) { try ports.overrides() }
        }

        // Removed emulators join the disabled list so auto-detection does
        // not resurrect them on the next launch.
        let draftIDs = Set(draft.emulators.map(\.id))
        config.disabledEmulatorIDs = Set(saved.disabledEmulatorIDs)
            .union(saved.emulators.map(\.id).filter { !draftIDs.contains($0) })
            .sorted()
        config.emulators = draft.emulators.map { PreferencesModel.normalizedEmulator($0) }
        config.platforms = (draft.platforms ?? saved.platforms).map { PreferencesModel.normalizedPlatform($0) }

        config.localGames = draft.directories.localGames
        config.downloadArtwork = features.downloadArtwork
        config.pinSystemCursor = features.pinSystemCursor
        config.gunDaemonEnabled = features.gunDaemonEnabled
        config.gunCursorEnabled = features.gunCursorEnabled
        if let appearance = draft.appearance {
            config.appearanceMode = appearance.appearanceMode
            config.gameTileCaptions = appearance.gameTileCaptions
            config.launchesGamesDirectly = appearance.launchesGamesDirectly
            config.showsBoxesIn3D = appearance.showsBoxesIn3D
            config.hiddenSidebarFilterIDs = appearance.hiddenSidebarFilterIDs
            config.consoleNameRegion = appearance.consoleNameRegion
        }
        config.hiddenControlChoiceIDs = draft.cabinet.hiddenControlChoiceIDs
        config.metadataAgents = draft.metadataSources
        config.consoleEmulators = draft.consoleEmulators ?? saved.consoleEmulators
        // Legacy mouse indices were migrated into `mameMappings` on load;
        // the window has always dropped the stale copy on save.
        config.gunMAME = nil
        return Result(config: config, problems: problems)
    }

    private enum DataFolder {
        case support, cache

        var emptyMessage: String {
            switch self {
            case .support: String(localized: "Support directory cannot be empty.")
            case .cache: String(localized: "Cache directory cannot be empty.")
            }
        }

        func missingMessage(_ path: String, saved: String) -> String {
            switch self {
            case .support: String(localized: "Support directory \(path) does not exist; still using \(saved).")
            case .cache: String(localized: "Cache directory \(path) does not exist; still using \(saved).")
            }
        }
    }

    /// A changed folder must exist: a mistyped one would look like an empty
    /// library.
    private static func directory(
        _ folder: DataFolder, _ path: String, saved: URL, exists: (String) -> Bool
    ) throws -> URL {
        guard !path.isEmpty else {
            throw PreferencesModel.ValidationError(message: folder.emptyMessage)
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard url.path != saved.path else { return saved }
        guard exists(url.path) else {
            throw PreferencesModel.ValidationError(message: folder.missingMessage(path, saved: saved.path))
        }
        return url
    }
}
