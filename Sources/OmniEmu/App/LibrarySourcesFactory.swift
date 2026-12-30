import Foundation

/// Where the library's games come from: the emulators' providers and which
/// of them runs which console.
@MainActor
struct LibrarySources {
    var providers: [EmulatorProvider] = []
    /// Consoles the sidebar lists even without games.
    var configuredConsoles: [ConsoleCatalog.Console] = []
    var consoleEmulators = ConsoleEmulatorSelection.automatic
}

/// Builds the library's sources at launch, and again when a Preferences
/// save changes what they are built from.
@MainActor
struct LibrarySourcesFactory {
    let host: HostServices
    let gameMappings: MAMEGameMappingStore
    let manualMedia: ManualMediaStore
    let padLayouts: PadLaunchLayouts
    let resuming: GameResuming
    let mameScripting: MAMESuspendScripting?
    let libretroCores: LibretroCoreStore
    let coinPrice: CoinPriceReading

    func make(for config: AppConfig) -> LibrarySources {
        let available = config.availableEmulators(fs: host.files)
        let consoleEmulators = ConsoleEmulatorSelection(
            picks: config.consoleEmulators,
            emulators: available,
            platforms: config.platforms,
            storage: config.storage
        )
        let gameFacts = available.reduce(into: [:]) { facts, emulator in
            facts.merge(EmulatorBackend.backend(id: emulator.id)?.gameFacts(emulator, host) ?? [:]) { first, _ in first }
        }
        return LibrarySources(
            providers: available.compactMap {
                provider($0, config: config, consoleEmulators: consoleEmulators, gameFacts: gameFacts)
            },
            configuredConsoles: config.emulatorSelection.runnablePlatforms,
            consoleEmulators: consoleEmulators
        )
    }

    private func provider(
        _ emulator: EmulatorConfig,
        config: AppConfig,
        consoleEmulators: ConsoleEmulatorSelection,
        gameFacts: [String: GameFactsSource]
    ) -> EmulatorProvider? {
        EmulatorProviderFactory.make(
            config: consoleEmulators.addingPlatformFolders(to: emulator),
            dependencies: EmulatorProviderFactory.Dependencies(
                host: host,
                recoilOutput: AppConfigChanges.recoil(config).enabled,
                paths: config.paths,
                // catver.ini is metadata (arcade genres), not artwork;
                // fetch it even when artwork downloads are off.
                allowCategoryDownload: true,
                mameMappings: config.mameMappings,
                gunCalibration: config.gunCalibration,
                gameMappings: gameMappings,
                mamePortOverrides: config.mamePortOverrides,
                manualMedia: manualMedia,
                resuming: resuming,
                mameSuspendScripting: mameScripting,
                padLayouts: padLayouts,
                pickedConsoles: consoleEmulators.pickedConsoles(for: emulator.id),
                consoleKeys: consoleEmulators.consoleKeys(runBy: emulator.id),
                gameFacts: gameFacts,
                libretroCores: libretroCores,
                coinPrice: coinPrice
            )
        )
    }
}
