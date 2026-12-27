import Foundation

/// Compares two configs in the terms the running app cares about. Pure, so
/// every "what did this Preferences save change" decision is testable
/// without windows, services or hardware.
enum AppConfigChanges {
    /// Game sources the emulator providers were built from: backend ids,
    /// executables, launch arguments, the platforms' folders and which
    /// emulator runs which console.
    static func gameSourcesChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        !emulatorConfigsMatch(previous.emulators, next.emulators)
            || previous.platforms != next.platforms
            || previous.consoleEmulators != next.consoleEmulators
    }

    static func pathsChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        previous.paths != next.paths
    }

    /// The recoil service holds its config and paths, so either changing
    /// means it must be rebuilt.
    static func recoilChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        pathsChanged(previous, next) || !recoilConfigsMatch(recoil(previous), recoil(next))
    }

    /// Inputs of the artwork resolver and the fetchers: per-emulator
    /// artwork folders, data paths, the thumbnail system map and the
    /// metadata sources' settings.
    static func artworkLookupChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        pathsChanged(previous, next)
            || artworkDirectories(previous) != artworkDirectories(next)
            || previous.thumbnailSystems != next.thumbnailSystems
            || previous.metadataAgents != next.metadataAgents
    }

    /// Inputs of the artwork image loader the grids hold: folders and paths
    /// (the thumbnail map only matters to downloads).
    static func artworkPreviewsChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        pathsChanged(previous, next) || artworkDirectories(previous) != artworkDirectories(next)
    }

    static func sindenThicknessChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        sinden(previous).borderThickness != sinden(next).borderThickness
    }

    /// Settings baked into MAME's launch plan when its provider was built:
    /// controller mappings, Reaper bindings, global port overrides, aim
    /// calibration (launch environment) and whether recoil asks MAME for
    /// `-output network`.
    static func mameLaunchSettingsChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        previous.mameMappings != next.mameMappings
            || previous.reaperBindings != next.reaperBindings
            || previous.mamePortOverrides != next.mamePortOverrides
            || previous.gunCalibration != next.gunCalibration
            || recoil(previous).enabled != recoil(next).enabled
    }

    /// Per-emulator artwork folders, first entry per backend id winning.
    static func artworkDirectories(_ config: AppConfig) -> [String: [String]] {
        Dictionary(config.emulatorsWithPlatformFolders.map { ($0.id, $0.artworkDirectories) }, uniquingKeysWith: { first, _ in first })
    }

    /// A nil recoil config means disabled.
    static func recoil(_ config: AppConfig) -> RecoilConfig {
        config.recoil ?? RecoilConfig(enabled: false)
    }

    /// A nil Sinden config means the mode is off.
    static func sinden(_ config: AppConfig) -> SindenBorderConfig {
        config.sindenBorder ?? SindenBorderConfig(enabled: false)
    }

    static func recoilConfigsMatch(_ lhs: RecoilConfig, _ rhs: RecoilConfig) -> Bool {
        lhs.enabled == rhs.enabled
            && lhs.host == rhs.host
            && lhs.port == rhs.port
            && lhs.gunSlots == rhs.gunSlots
            && lhs.screenMode == rhs.screenMode
    }

    static func emulatorConfigsMatch(_ lhs: [EmulatorConfig], _ rhs: [EmulatorConfig]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { left, right in
            left.id == right.id
                && left.displayName == right.displayName
                && left.executable == right.executable
                && left.mediaDirectories == right.mediaDirectories
                && left.artworkDirectories == right.artworkDirectories
                && left.extraArgs == right.extraArgs
                && left.lightgunExtraArgs == right.lightgunExtraArgs
        }
    }
}

/// A saved setting the running app cannot honour: the objects that use it
/// captured the launch-time value, so it takes effect after a relaunch.
enum UnappliedChange: String, CaseIterable, Equatable, Sendable {
    /// Emulator providers (and the cabinet's MAME directory) are built once.
    case gameSources
    /// The cabinet window is placed on its screen at launch.
    case cabinetScreen
    /// Favorites, library cache, Get Info overrides, game mappings, gun
    /// players and the volume registry keep their launch-time locations.
    case dataLocations
    /// MAME's launch plan captured mappings, bindings, calibration and the
    /// recoil output flag.
    case mameLaunchSettings
    /// The virtual-HID gun pipeline (extension, watchdog, cursor filter,
    /// cabinet input) is chosen at launch.
    case gunDaemon
    /// The cursor controller reads the pin setting once.
    case systemCursorPinning
    /// Grids keep the artwork loader built at launch; only downloads see the
    /// new folders.
    case artworkPreviews

    /// Every setting in `current` that differs from what the running
    /// objects were built with (`launched`), in declaration order. Measured
    /// against the launch config, not the previous save, so a change stays
    /// listed until relaunch and disappears if the user reverts it.
    static func between(launched: AppConfig, current: AppConfig) -> [UnappliedChange] {
        allCases.filter { $0.differs(launched, current) }
    }

    /// One line for logs and the Preferences window.
    var summary: String {
        switch self {
        case .gameSources:
            return "Platform changes (folders, emulators, executables, arguments) apply after restart; rescans use the launch-time emulators."
        case .cabinetScreen:
            return "The cabinet screen applies after restart."
        case .dataLocations:
            return "Recoil and artwork use the new data locations now; favorites, the library cache, game info and mappings move after restart."
        case .mameLaunchSettings:
            return "MAME mappings, Reaper bindings, aim calibration bounds and the recoil output flag reach MAME after restart."
        case .gunDaemon:
            return "Switching the virtual-HID gun pipeline applies after restart."
        case .systemCursorPinning:
            return "System cursor pinning applies after restart."
        case .artworkPreviews:
            return "Library previews keep the launch-time artwork folders until restart; downloads use the new ones."
        }
    }

    private func differs(_ launched: AppConfig, _ current: AppConfig) -> Bool {
        switch self {
        case .gameSources: return AppConfigChanges.gameSourcesChanged(launched, current)
        case .cabinetScreen: return launched.cabinetScreenIndex != current.cabinetScreenIndex
        case .dataLocations: return AppConfigChanges.pathsChanged(launched, current)
        case .mameLaunchSettings: return AppConfigChanges.mameLaunchSettingsChanged(launched, current)
        case .gunDaemon: return launched.gunDaemonEnabled != current.gunDaemonEnabled
        case .systemCursorPinning: return launched.pinSystemCursor != current.pinSystemCursor
        case .artworkPreviews: return AppConfigChanges.artworkPreviewsChanged(launched, current)
        }
    }
}

/// Decides whether a Preferences save rescans the library. The emulator
/// providers are fixed at launch, so no config change alters what a scan
/// finds; a scan is still worth its cost when its completion does work
/// that depends on the new config:
/// - game sources changed: the post-scan volume-registry refresh picks up
///   the new referenced media/artwork volumes (and the user expects the
///   list to refresh after editing folders);
/// - artwork downloads newly apply: the post-scan hook is what starts
///   `fetchMissing`, so enabling downloads or rebuilding the lookup while
///   they are on needs a scan to kick it.
/// Everything else (recoil, Sinden, cursor, calibration, mappings) is
/// handled live or reported as unapplied without touching the library.
enum LibraryRescanPolicy {
    static func shouldRescan(previous: AppConfig, next: AppConfig) -> Bool {
        AppConfigChanges.gameSourcesChanged(previous, next) || startsArtworkDownloads(previous: previous, next: next)
    }

    static func startsArtworkDownloads(previous: AppConfig, next: AppConfig) -> Bool {
        guard next.downloadArtwork else { return false }
        return !previous.downloadArtwork || AppConfigChanges.artworkLookupChanged(previous, next)
    }
}
