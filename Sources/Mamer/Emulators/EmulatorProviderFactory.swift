import Foundation

/// Maps `EmulatorConfig` entries to provider instances through each
/// backend's own descriptor (`EmulatorBackend`); nothing here knows any
/// one emulator.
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
        /// The players' own pads and layouts.
        var padLayouts: PadLaunchLayouts?
        /// Consoles the user picked this emulator for.
        var pickedConsoles: [PickedConsole]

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
             mameSuspendScripting: MAMESuspendScripting? = nil,
             padLayouts: PadLaunchLayouts? = nil,
             pickedConsoles: [PickedConsole] = []) {
            self.padLayouts = padLayouts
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
            self.pickedConsoles = pickedConsoles
        }

        /// The scanner a provider lists with: the directory scan plus the
        /// dragged-in media, or nil (the provider's default) without any.
        func mediaScanner(for emulatorID: String) -> MediaScanning? {
            guard let manualMedia else { return nil }
            let fs = DefaultFileSystem()
            // Media dragged in for an emulator the user has since picked
            // this one over comes along.
            let owners = [emulatorID] + pickedConsoles.flatMap(\.sourceEmulatorIDs)
            return owners.reduce(MediaScannerImpl(fs: fs) as MediaScanning) {
                ManualMediaScanner(base: $0, emulatorID: $1, source: manualMedia, fs: fs)
            }
        }
    }

    /// Every backend, in the order pickers show them.
    static var knownBackends: [EmulatorBackend] { EmulatorBackend.all }

    /// Stable backend ids, sorted for pickers.
    static var backendIDs: [String] {
        knownBackends.map(\.id).sorted()
    }

    @MainActor
    static func make(config: EmulatorConfig, dependencies: Dependencies = Dependencies()) -> EmulatorProvider? {
        guard let backend = EmulatorBackend.backend(id: config.id) else {
            NSLog("Unknown emulator id %@ in config; skipping", config.id)
            return nil
        }
        return backend.makeProvider(config, dependencies)
    }

    /// Whether `url` can be dragged into the library for this backend.
    static func canImport(_ url: URL, isDirectory: Bool, emulatorID: String) -> Bool {
        importAction(for: url, isDirectory: isDirectory, emulatorID: emulatorID) != nil
    }

    /// What dragging `url` into the library does for this backend; nil
    /// when the backend does not take it.
    static func importAction(for url: URL, isDirectory: Bool, emulatorID: String) -> MediaImportAction? {
        EmulatorBackend.backend(id: emulatorID)?.imports.action(for: url, isDirectory: isDirectory)
    }

    /// Consoles a configuration of this backend can produce, through the
    /// backend's own descriptor (ConsoleCatalog delegates here so the list
    /// logic lives next to the backend identity).
    static func configuredConsoles(
        emulatorID: String,
        softwareListMachines: [String],
        hasArcadeDirectories: Bool
    ) -> [ConsoleCatalog.Console] {
        EmulatorBackend.backend(id: emulatorID)?.configuredConsoles(softwareListMachines, hasArcadeDirectories) ?? []
    }
}
