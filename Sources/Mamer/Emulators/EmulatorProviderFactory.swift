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
        /// Global MAME port overrides (the ctrlr file's default system).
        var mamePortOverrides: MAMEPortOverrides
        /// Media the user dragged into the library; each provider lists
        /// its own share besides its scanned directories.
        var manualMedia: ManualMediaSource?
        /// Continues games left through the in-game overlay.
        var resuming: GameResuming?
        var mameSuspendScripting: MAMESuspendScripting?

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
             reaperBindings: ReaperBindingConfig? = nil,
             mamePortOverrides: MAMEPortOverrides = MAMEPortOverrides(),
             manualMedia: ManualMediaSource? = nil,
             resuming: GameResuming? = nil,
             mameSuspendScripting: MAMESuspendScripting? = nil) {
            self.recoilOutput = recoilOutput
            self.paths = paths
            self.allowCategoryDownload = allowCategoryDownload
            self.mameMappings = mameMappings
            self.gunCalibration = gunCalibration
            self.gameMappings = gameMappings
            self.reaperBindings = reaperBindings
            self.mamePortOverrides = mamePortOverrides
            self.manualMedia = manualMedia
            self.resuming = resuming
            self.mameSuspendScripting = mameSuspendScripting
        }

        /// The scanner a provider lists with: the directory scan plus the
        /// dragged-in media, or nil (the provider's default) without any.
        func mediaScanner(for emulatorID: String) -> MediaScanning? {
            guard let manualMedia else { return nil }
            let fs = DefaultFileSystem()
            return ManualMediaScanner(base: MediaScannerImpl(fs: fs), emulatorID: emulatorID, source: manualMedia, fs: fs)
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
        (BackendID.dosboxStaging, "DOSBox Staging"),
        (BackendID.dolphin, "Dolphin"),
        (BackendID.libretro, LibretroProvider.builtInName),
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
        /// What can be dragged into the library for this backend.
        var imports = MediaImportRule.none
    }

    /// Behavior keyed by the same ids as `knownBackends`.
    @MainActor
    private static let behaviors: [String: BackendBehavior] = [
        BackendID.mame: BackendBehavior(makeProvider: { config, deps in
            MAMEProvider(
                config: config,
                recoilOutput: deps.recoilOutput,
                paths: deps.paths,
                mediaScanner: deps.mediaScanner(for: BackendID.mame),
                allowCategoryDownload: deps.allowCategoryDownload,
                mameMappings: deps.mameMappings,
                gunCalibration: deps.gunCalibration,
                reaperBindings: deps.reaperBindings,
                globalPorts: deps.mamePortOverrides,
                gameMappings: deps.gameMappings,
                resuming: deps.resuming,
                suspendScripting: deps.mameSuspendScripting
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
        }, imports: MediaImportRule(extensions: ["zip"])),
        BackendID.pcsx2: BackendBehavior(makeProvider: { config, deps in
            PCSX2Provider(config: config, mediaScanner: deps.mediaScanner(for: BackendID.pcsx2), resuming: deps.resuming)
        }, configuredConsoles: { _, _ in [PCSX2Provider.console] },
        imports: MediaImportRule(extensions: PCSX2Provider.discExtensions)),
        BackendID.duckStation: BackendBehavior(makeProvider: { config, deps in
            DuckStationProvider(
                config: config,
                mediaScanner: deps.mediaScanner(for: BackendID.duckStation),
                resuming: deps.resuming
            )
        }, configuredConsoles: { _, _ in [DuckStationProvider.console] },
        imports: MediaImportRule(extensions: DuckStationProvider.discExtensions)),
        BackendID.rpcs3: BackendBehavior(makeProvider: { config, deps in
            RPCS3Provider(config: config, mediaScanner: deps.mediaScanner(for: BackendID.rpcs3))
        }, configuredConsoles: { _, _ in [RPCS3Provider.console] },
        imports: MediaImportRule(extensions: ["iso"], folders: true, installExtensions: ["pkg"])),
        BackendID.retroArch: BackendBehavior(makeProvider: { config, deps in
            RetroArchProvider(config: config, resuming: deps.resuming)
        }, configuredConsoles: { _, _ in [] }),
        BackendID.dosboxStaging: BackendBehavior(makeProvider: { config, deps in
            DOSBoxStagingProvider(
                config: config,
                workspace: DOSGameWorkspaceImpl(directory: DOSGameWorkspaceImpl.defaultDirectory(paths: deps.paths)),
                catalogs: DOSGameCatalogStore.standard(cacheDirectory: deps.paths.cacheDirectory),
                identificationCache: DOSIdentificationCacheImpl(cacheDirectory: deps.paths.cacheDirectory),
                mediaScanner: deps.mediaScanner(for: BackendID.dosboxStaging)
            )
        }, configuredConsoles: { _, _ in [DOSBoxStagingProvider.console] },
        imports: MediaImportRule(extensions: DOSBoxStagingProvider.archiveExtensions, folders: true)),
        BackendID.dolphin: BackendBehavior(makeProvider: { config, deps in
            DolphinProvider(config: config, mediaScanner: deps.mediaScanner(for: BackendID.dolphin))
        }, configuredConsoles: { _, _ in [DolphinProvider.gameCube, DolphinProvider.wii] },
        imports: MediaImportRule(extensions: DolphinProvider.discExtensions)),
        BackendID.libretro: BackendBehavior(makeProvider: { config, deps in
            LibretroProvider(
                config: config,
                folders: LibretroPlayerFolders(paths: deps.paths),
                cores: LibretroCoreStoreImpl(directory: LibretroPlayerFolders(paths: deps.paths).cores),
                mediaScanner: deps.mediaScanner(for: BackendID.libretro),
                resuming: deps.resuming
            )
        }, configuredConsoles: { _, _ in LibretroSystem.all.map(\.console) },
        imports: MediaImportRule(extensions: LibretroProvider.gameExtensions)),
    ]

    @MainActor
    static func make(config: EmulatorConfig, dependencies: Dependencies = Dependencies()) -> EmulatorProvider? {
        guard let behavior = behaviors[config.id] else {
            NSLog("Unknown emulator id %@ in config; skipping", config.id)
            return nil
        }
        return behavior.makeProvider(config, dependencies)
    }

    /// Whether `url` can be dragged into the library for this backend.
    static func canImport(_ url: URL, isDirectory: Bool, emulatorID: String) -> Bool {
        importAction(for: url, isDirectory: isDirectory, emulatorID: emulatorID) != nil
    }

    /// What dragging `url` into the library does for this backend; nil
    /// when the backend does not take it.
    static func importAction(for url: URL, isDirectory: Bool, emulatorID: String) -> MediaImportAction? {
        MainActor.assumeIsolated {
            behaviors[emulatorID]?.imports.action(for: url, isDirectory: isDirectory)
        }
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
