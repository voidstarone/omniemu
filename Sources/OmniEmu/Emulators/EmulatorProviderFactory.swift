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
        /// The Mac's services, for the factory to pick from.
        let host: HostServices
        var recoilOutput: Bool
        var paths: AppPaths
        var allowCategoryDownload: Bool
        var mameMappings: MAMEMappingConfig?
        var gunCalibration: [Int: GunCalibrationConfig]?
        var gameMappings: MAMEGameMappingStore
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
        /// Every console this emulator runs; nil for all it can.
        var consoleKeys: [String]?
        /// Other emulators' game databases, by console key.
        var gameFacts: [String: GameFactsSource]
        /// The app's one store of cores; nil makes the provider its own.
        var libretroCores: LibretroCoreStore?
        /// What arcade cabinets ask for a coin.
        var coinPrice: CoinPriceReading?

        @MainActor
        init(host: HostServices,
             recoilOutput: Bool = false,
             paths: AppPaths,
             allowCategoryDownload: Bool = true,
             mameMappings: MAMEMappingConfig? = nil,
             gunCalibration: [Int: GunCalibrationConfig]? = nil,
             gameMappings: MAMEGameMappingStore,
             mamePortOverrides: MAMEPortOverrides = MAMEPortOverrides(),
             manualMedia: ManualMediaSource? = nil,
             resuming: GameResuming? = nil,
             mameSuspendScripting: MAMESuspendScripting? = nil,
             padLayouts: PadLaunchLayouts? = nil,
             pickedConsoles: [PickedConsole] = [],
             consoleKeys: [String]? = nil,
             gameFacts: [String: GameFactsSource] = [:],
             libretroCores: LibretroCoreStore? = nil,
             coinPrice: CoinPriceReading? = nil) {
            self.host = host
            self.coinPrice = coinPrice
            self.libretroCores = libretroCores
            self.gameFacts = gameFacts
            self.padLayouts = padLayouts
            self.recoilOutput = recoilOutput
            self.paths = paths
            self.allowCategoryDownload = allowCategoryDownload
            self.mameMappings = mameMappings
            self.gunCalibration = gunCalibration
            self.gameMappings = gameMappings
            self.mamePortOverrides = mamePortOverrides
            self.manualMedia = manualMedia
            self.resuming = resuming
            self.mameSuspendScripting = mameSuspendScripting
            self.pickedConsoles = pickedConsoles
            self.consoleKeys = consoleKeys
        }

        /// The scanner a provider lists with: the directory scan plus the
        /// dragged-in media, if any.
        @MainActor
        func mediaScanner(for emulatorID: String) -> MediaScanning {
            guard let manualMedia else { return host.mediaScanner }
            let fs = host.files
            // Media dragged in for an emulator the user has since picked
            // this one over comes along.
            let owners = [emulatorID] + pickedConsoles.flatMap(\.sourceEmulatorIDs)
            return owners.reduce(host.mediaScanner) {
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
    static func make(config: EmulatorConfig, dependencies: Dependencies) -> EmulatorProvider? {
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
}
