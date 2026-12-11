import Foundation

/// Maps `EmulatorConfig` entries to provider instances. Backend identity
/// lives in one nonisolated table (`knownBackends`); each backend's
/// behavior (provider factory, console list) lives in one main-actor
/// table keyed by the same id, so adding an emulator means editing two
/// tables, never three parallel registrations that can drift.
enum EmulatorProviderFactory {
    /// Dependencies a provider factory may need. Most backends use only the
    /// config; the extra fields exist for MAME (recoil output flag, mappings,
    /// calibration) and are grouped so factories never take seven positional
    /// parameters with six of them discarded.
    struct Dependencies {
        var recoilOutput: Bool
        var paths: AppPaths
        var allowCategoryDownload: Bool
        var mameMappings: MAMEMappingConfig?
        var gunCalibration: [Int: GunCalibrationConfig]?
        var gameMappings: MAMEGameMappingStore
        var reaperBindings: ReaperBindingConfig?

        /// Main-actor isolated because the defaults construct main-actor
        /// types (`MAMEGameMappingStore`); every call site already runs on
        /// the main actor.
        @MainActor
        init(recoilOutput: Bool = false,
             paths: AppPaths = .defaultPaths(),
             allowCategoryDownload: Bool = true,
             mameMappings: MAMEMappingConfig? = nil,
             gunCalibration: [Int: GunCalibrationConfig]? = nil,
             gameMappings: MAMEGameMappingStore = MAMEGameMappingStore(),
             reaperBindings: ReaperBindingConfig? = nil) {
            self.recoilOutput = recoilOutput
            self.paths = paths
            self.allowCategoryDownload = allowCategoryDownload
            self.mameMappings = mameMappings
            self.gunCalibration = gunCalibration
            self.gameMappings = gameMappings
            self.reaperBindings = reaperBindings
        }
    }

    /// Stable backend ids and display names, sorted for pickers. The
    /// Preferences window and setup wizard use this instead of hard-coding
    /// backend names. Nonisolated pure data.
    static let knownBackends: [(id: String, displayName: String)] = [
        (BackendID.mame, "MAME"),
        (BackendID.pcsx2, "PCSX2"),
        (BackendID.duckStation, "DuckStation"),
        (BackendID.rpcs3, "RPCS3"),
        (BackendID.retroArch, "RetroArch"),
    ]

    /// Stable backend ids, sorted for pickers.
    static var backendIDs: [String] {
        knownBackends.map(\.id).sorted()
    }

    private struct BackendBehavior {
        let makeProvider: (EmulatorConfig, Dependencies) -> EmulatorProvider?
        /// Consoles a configuration of this backend can produce, regardless
        /// of whether games are scanned yet. MAME derives its list from the
        /// directory groups; console backends declare their one console;
        /// playlist-driven backends return [] (cannot be enumerated).
        let configuredConsoles: (_ softwareListMachines: [String], _ hasArcadeDirectories: Bool) -> [ConsoleCatalog.Console]
    }

    /// Behavior keyed by the same ids as `knownBackends`.
    @MainActor
    private static let behaviors: [String: BackendBehavior] = [
        BackendID.mame: BackendBehavior(makeProvider: { config, deps in
            MAMEProvider(
                config: config,
                recoilOutput: deps.recoilOutput,
                paths: deps.paths,
                allowCategoryDownload: deps.allowCategoryDownload,
                mameMappings: deps.mameMappings,
                gunCalibration: deps.gunCalibration,
                reaperBindings: deps.reaperBindings,
                gameMappings: deps.gameMappings
            )
        }, configuredConsoles: { softwareListMachines, hasArcadeDirectories in
            var consoles: [ConsoleCatalog.Console] = []
            if hasArcadeDirectories {
                consoles.append(ConsoleCatalog.Console(key: "arcade", title: "Arcade"))
            }
            for machine in softwareListMachines {
                let console = ConsoleCatalog.console(forMAMESoftwareList: machine)
                    ?? ConsoleCatalog.Console(key: machine, title: GameDefinition.prettySystem(machine))
                if !consoles.contains(console) {
                    consoles.append(console)
                }
            }
            return consoles
        }),
        BackendID.pcsx2: BackendBehavior(makeProvider: { config, _ in
            PCSX2Provider(config: config)
        }, configuredConsoles: { _, _ in [PCSX2Provider.console] }),
        BackendID.duckStation: BackendBehavior(makeProvider: { config, _ in
            DuckStationProvider(config: config)
        }, configuredConsoles: { _, _ in [DuckStationProvider.console] }),
        BackendID.rpcs3: BackendBehavior(makeProvider: { config, _ in
            RPCS3Provider(config: config)
        }, configuredConsoles: { _, _ in [RPCS3Provider.console] }),
        BackendID.retroArch: BackendBehavior(makeProvider: { config, _ in
            RetroArchProvider(config: config)
        }, configuredConsoles: { _, _ in [] }),
    ]

    @MainActor
    static func make(config: EmulatorConfig, dependencies: Dependencies = Dependencies()) -> EmulatorProvider? {
        guard let behavior = behaviors[config.id] else {
            NSLog("Unknown emulator id %@ in config; skipping", config.id)
            return nil
        }
        return behavior.makeProvider(config, dependencies)
    }

    /// Consoles a configuration of this backend can produce, through the
    /// backend's own descriptor (ConsoleCatalog delegates here so the list
    /// logic lives next to the backend identity).
    static func configuredConsoles(
        emulatorID: String,
        softwareListMachines: [String],
        hasArcadeDirectories: Bool
    ) -> [ConsoleCatalog.Console] {
        MainActor.assumeIsolated {
            behaviors[emulatorID]?.configuredConsoles(softwareListMachines, hasArcadeDirectories) ?? []
        }
    }
}
