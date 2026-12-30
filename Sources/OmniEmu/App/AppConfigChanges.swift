import Foundation

/// Compares two configs in the terms the running app cares about. Pure, so
/// every "what did this Preferences save change" decision is testable
/// without windows, services or hardware.
enum AppConfigChanges {
    /// Whether both hold the same settings, as config.plist would store them.
    static func matches(_ lhs: AppConfig, _ rhs: AppConfig) -> Bool {
        func stored(_ config: AppConfig) -> NSDictionary? {
            let data = try? PropertyListEncoder().encode(config)
            return data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? NSDictionary
        }
        guard let left = stored(lhs), let right = stored(rhs) else { return false }
        return left == right
    }

    /// Everything the emulator providers are built from: backend ids,
    /// executables, launch arguments, the platforms' folders and which
    /// emulator runs which console.
    static func gameSourcesChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        !emulatorConfigsMatch(previous.emulators, next.emulators)
            || folders(previous) != folders(next)
            || previous.consoleEmulators != next.consoleEmulators
    }

    /// The platforms without what only matters when a game starts or is shown.
    private static func folders(_ config: AppConfig) -> [PlatformConfig] {
        config.platforms.map {
            var platform = $0
            platform.copiesRemoteGames = false
            platform.isShown = true
            return platform
        }
    }

    /// The part of the game sources that decides which games a scan finds;
    /// names and arguments do not.
    static func foundGamesChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        func scanned(_ config: AppConfig) -> [EmulatorConfig] {
            config.emulators.map {
                EmulatorConfig(id: $0.id, displayName: "", executable: $0.executable, mediaDirectories: $0.mediaDirectories)
            }
        }
        return !emulatorConfigsMatch(scanned(previous), scanned(next))
            || previous.platforms.map(\.key) != next.platforms.map(\.key)
            || previous.platforms.map(\.gameDirectories) != next.platforms.map(\.gameDirectories)
            || previous.platforms.map(\.usesDefaultFolder) != next.platforms.map(\.usesDefaultFolder)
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
    /// controller mappings, global port overrides, aim
    /// calibration (launch environment) and whether recoil asks MAME for
    /// `-output network`.
    static func mameLaunchSettingsChanged(_ previous: AppConfig, _ next: AppConfig) -> Bool {
        previous.mameMappings != next.mameMappings
            || previous.mamePortOverrides != next.mamePortOverrides
            || previous.gunCalibration != next.gunCalibration
            || recoil(previous).enabled != recoil(next).enabled
    }

    /// Per-emulator artwork folders, first entry per backend id winning.
    static func artworkDirectories(_ config: AppConfig) -> [String: [String]] {
        Dictionary(config.emulatorsWithPlatformFolders.map { ($0.id, $0.artworkDirectories) }, uniquingKeysWith: { first, _ in first })
    }

    /// A nil recoil config means disabled, and so does light guns being off.
    static func recoil(_ config: AppConfig) -> RecoilConfig {
        var recoil = config.recoil ?? RecoilConfig(enabled: false)
        recoil.enabled = recoil.enabled && config.usesLightGuns
        return recoil
    }

    /// A nil Sinden config means the mode is off, and so does its feature
    /// being off.
    static func sinden(_ config: AppConfig) -> SindenBorderConfig {
        var sinden = config.sindenBorder ?? SindenBorderConfig(enabled: false)
        sinden.enabled = sinden.enabled && config.usesSinden
        return sinden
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

/// The gun settings as they apply. The stored ones stay as the user left
/// them while the feature is off.
extension AppConfig {
    var usesLightGuns: Bool { features.isOn(.lightGuns) }
    var usesSinden: Bool { usesLightGuns && features.isOn(.sinden) }
    var usesGunDriver: Bool { usesLightGuns && gunDaemonEnabled }
    var gunsMoveSystemCursor: Bool { usesGunDriver && gunCursorEnabled }
    var pinsSystemCursor: Bool { usesLightGuns && pinSystemCursor }
}

/// Decides whether a Preferences save rescans the library:
/// - game sources changed: other platform folders or emulators find other
///   games, and the post-scan volume-registry refresh picks up the new
///   referenced media/artwork volumes;
/// - artwork downloads newly apply: the post-scan hook is what starts
///   `fetchMissing`, so enabling downloads or rebuilding the lookup while
///   they are on needs a scan to kick it.
/// Everything else (recoil, Sinden, cursor, calibration, mappings) is
/// handled live or reported as unapplied without touching the library.
enum LibraryRescanPolicy {
    static func shouldRescan(previous: AppConfig, next: AppConfig) -> Bool {
        AppConfigChanges.foundGamesChanged(previous, next) || startsArtworkDownloads(previous: previous, next: next)
    }

    static func startsArtworkDownloads(previous: AppConfig, next: AppConfig) -> Bool {
        guard next.downloadArtwork else { return false }
        return !previous.downloadArtwork || AppConfigChanges.artworkLookupChanged(previous, next)
    }
}
