import AppKit
import GunCalibrationLib
import GunWatchdogLib

/// Everything the app builds once setup is complete. Exists only after
/// launch, so nothing can reach a collaborator before it is built.
struct LaunchServices {
    /// The config these services were built from. Settings captured here
    /// that a later Preferences save changes are reported as unapplied.
    let launchConfig: AppConfig
    let library: GameLibrary
    let metadata: MetadataServices
    let launchService: GameLaunchService
    let cursors: MultiCursorController
    /// Retained so the system extension request keeps its delegate.
    let gunDaemon: GunDaemonClient?
    /// Nil when the virtual-HID pipeline is off (nothing was registered).
    let gunWatchdogStatus: GunWatchdogStatus?
    let gunSerial: GunSerialController
    let libraryController: LibraryViewController
    let mainWindowController: MainWindowController
    let cabinetController: CabinetWindowController
    let gameSession: GameSessionCoordinator
    let gameOverlay: GameOverlayCoordinator
    let aimCalibration: AimCalibrationFlow
    let volumePrompt: LibraryVolumePrompt
    /// Per-game MAME control overrides, shared with the MAME provider and
    /// Get Info; Preferences lists them beside the global controls.
    let gameMappings: MAMEGameMappingStore
    /// Opens the pad layout editor, for Preferences.
    let padLayouts: PadLayoutPresenter

    /// Never leave an emulator running after Mamer quits. Querying the
    /// launchers covers both the library window path and cabinet mode.
    @MainActor
    func terminateRunningGames() {
        // A game busy saving quits by itself; a second quit signal would
        // cut the save short.
        let isSaving = gameOverlay.isSaving
        // Thaws a game the overlay froze, so it can act on the quit signal.
        gameOverlay.shutdown()
        guard !isSaving else { return }
        launchService.terminateRunningGames()
    }

    /// Explicit teardown: controllers must not remove observers from deinit
    /// because that would require hopping back to the main actor.
    @MainActor
    func tearDownControllers() {
        libraryController.tearDown()
        cabinetController.tearDown()
    }
}

/// Composition root: builds `LaunchServices` from the config in named
/// steps, in the order their side effects must happen (recoil and the
/// Sinden helper first, the gun pipeline before the cursors start, windows
/// last). Showing the windows and the first scan are the caller's next
/// step.
@MainActor
struct LaunchServicesFactory {
    /// What the services ask of the app once running.
    struct Hooks {
        /// The current config (Preferences can replace it after launch).
        let currentConfig: @MainActor () -> AppConfig?
        /// Cabinet toggle from the library window and its toolbar.
        let toggleCabinet: @MainActor () -> Void
        /// Cabinet-mode Sinden toggle; returns the new state.
        let toggleSindenMode: @MainActor () -> Bool?
        let aimCalibration: AimCalibrationFlow.Hooks
    }

    let config: AppConfig
    let recoil: RecoilCoordinator
    let sinden: SindenModeCoordinator
    let watchdog: GunWatchdogService
    let aimCorrectionSync: GunAimCorrectionSyncing
    let controlChoices: ControlChoiceCatalog
    let cabinetMemory: CabinetModeMemory
    let hooks: Hooks

    func make() -> LaunchServices {
        // Recoil feedback is live from app launch.
        recoil.start(with: config)
        // Sinden border: light gun games get the tracking border while the
        // mode is on.
        sinden.start(with: config)

        let stores = makeStores()
        let suspension = makeSuspension()
        let library = makeLibrary(stores, suspension: suspension)
        let scanProgress = makeScanProgress(observing: library)
        let metadata = MetadataServices(
            config: config,
            infoOverrides: stores.infoOverrides,
            fetchedMetadata: stores.fetchedMetadata,
            progress: scanProgress
        )
        let launchService = GameLaunchService(library: library)

        let cursors = makeCursors()
        let gunPipeline = startGunPipeline()
        cursors.start()
        let gunSerial = makeGunSerial(feedingFrom: cursors)

        let padLayouts = PadLayoutPresenter(
            store: stores.padLayouts,
            executables: emulatorExecutables().mapValues(\.path)
        )
        let libraryController = makeLibraryController(
            library: library,
            padLayouts: padLayouts,
            stores: stores,
            metadata: metadata,
            launchService: launchService,
            scanProgress: scanProgress
        )
        let mainWindowController = makeMainWindow(libraryController)
        let cabinetController = makeCabinet(
            library: library,
            favorites: stores.favorites,
            metadata: metadata,
            launchService: launchService,
            cursors: cursors,
            mainWindowController: mainWindowController,
            scanProgress: scanProgress
        )

        let gameOverlay = GameOverlayCoordinator(
            display: GameOverlayPanelController(artworkLoader: metadata.loader),
            menuShortcuts: EmulatorMenuShortcutReaderImpl(executables: emulatorExecutables()),
            suspension: suspension.games,
            controls: LibretroGameControlImpl(folders: LibretroPlayerFolders(paths: config.paths)),
            quitGame: { [weak launchService] in launchService?.terminateRunningGames() }
        )
        let gameSession = GameSessionCoordinator(
            aimCorrectionSync: aimCorrectionSync,
            currentConfig: hooks.currentConfig,
            gunSerial: gunSerial,
            sinden: sinden,
            overlay: gameOverlay,
            mainWindowController: mainWindowController,
            cabinetController: cabinetController
        )
        gameSession.attach(to: launchService)

        return LaunchServices(
            launchConfig: config,
            library: library,
            metadata: metadata,
            launchService: launchService,
            cursors: cursors,
            gunDaemon: gunPipeline.daemon,
            gunWatchdogStatus: gunPipeline.watchdogStatus,
            gunSerial: gunSerial,
            libraryController: libraryController,
            mainWindowController: mainWindowController,
            cabinetController: cabinetController,
            gameSession: gameSession,
            gameOverlay: gameOverlay,
            aimCalibration: AimCalibrationFlow(cursors: cursors, gunSerial: gunSerial, hooks: hooks.aimCalibration),
            volumePrompt: makeVolumePrompt(library: library),
            gameMappings: stores.gameMappings,
            padLayouts: padLayouts
        )
    }

    // MARK: - Library

    private struct Stores {
        let favorites: FavoriteStore
        let infoOverrides: GameInfoOverridesStore
        /// Agent results; read by the library, written by the fetchers.
        let fetchedMetadata: FetchedMetadataStore
        /// Shared between the MAME provider (launch-time ctrlr generation)
        /// and the Get Info panel (editor), so per-game edits reach the
        /// next launch without reloading anything.
        let gameMappings: MAMEGameMappingStore
        /// Files dragged into the library: listed by the providers,
        /// added and removed through the library.
        let manualMedia: ManualMediaStore
        /// Players' pads and button layouts: edited in Preferences and Get
        /// Info, read by the providers at launch.
        let padLayouts: PadLayoutStore
    }

    private func makeStores() -> Stores {
        let favorites = FavoriteStore(paths: config.paths)
        let infoOverrides = GameInfoOverridesStore(paths: config.paths)
        let gameMappings = MAMEGameMappingStore(paths: config.paths)
        return Stores(
            favorites: favorites,
            infoOverrides: infoOverrides,
            fetchedMetadata: FetchedMetadataStore(paths: config.paths),
            gameMappings: gameMappings,
            manualMedia: ManualMediaStore(paths: config.paths),
            padLayouts: PadLayoutStore(paths: config.paths)
        )
    }

    /// Saving a game's place on the way out, and continuing from it.
    private struct Suspension {
        let games: GameSuspensionImpl
        let mameScripting: MAMESuspendScripting?
    }

    private func makeSuspension() -> Suspension {
        let settings = TemporaryEmulatorSettings(paths: config.paths)
        // Left over when Mamer last quit before its game did.
        settings.restore()
        var backends: [String: GameSuspendBackend] = ResumeStateFormat.all.mapValues {
            SettingsSuspendBackendImpl(format: $0, temporarySettings: settings)
        }
        let mame = emulatorExecutables()[BackendID.mame].map { MAMESuspendBackendImpl(executable: $0) }
        backends[BackendID.mame] = mame
        backends[BackendID.libretro] = LibretroSuspendBackendImpl(folders: LibretroPlayerFolders(paths: config.paths))
        return Suspension(
            games: GameSuspensionImpl(backends: backends, store: SuspendedGameStore(paths: config.paths)),
            mameScripting: mame
        )
    }

    private func makeLibrary(_ stores: Stores, suspension: Suspension) -> GameLibrary {
        let consoleEmulators = ConsoleEmulatorSelection(picks: config.consoleEmulators, emulators: config.availableEmulators())
        return GameLibrary(
            providers: makeProviders(
                gameMappings: stores.gameMappings,
                manualMedia: stores.manualMedia,
                padLayouts: PadLaunchLayoutsImpl(store: stores.padLayouts),
                suspension: suspension,
                consoleEmulators: consoleEmulators
            ),
            favorites: stores.favorites,
            infoOverrides: stores.infoOverrides,
            fetchedMetadata: stores.fetchedMetadata,
            manualMedia: stores.manualMedia,
            repository: makeLibraryRepository(),
            configuredConsoles: configuredConsoles() + consoleEmulators.addedConsoles,
            consoleEmulators: consoleEmulators
        )
    }

    private func makeLibraryRepository() -> LibraryRepository {
        let fs = DefaultFileSystem()
        let repository = SQLiteLibraryRepository.openOrRecover(at: config.paths.libraryDatabase, fs: fs)
        LibraryRepositoryMigration.importLegacy(
            from: JSONLibraryRepository(fileURL: config.paths.legacyLibraryCache, fs: fs),
            into: repository,
            fs: fs
        )
        return repository
    }

    private func makeProviders(
        gameMappings: MAMEGameMappingStore,
        manualMedia: ManualMediaStore,
        padLayouts: PadLaunchLayouts,
        suspension: Suspension,
        consoleEmulators: ConsoleEmulatorSelection
    ) -> [EmulatorProvider] {
        let recoilOutput = AppConfigChanges.recoil(config).enabled
        return config.availableEmulators().compactMap {
            EmulatorProviderFactory.make(
                config: $0,
                dependencies: EmulatorProviderFactory.Dependencies(
                    recoilOutput: recoilOutput,
                    paths: config.paths,
                    // catver.ini is metadata (arcade genres), not artwork;
                    // fetch it even when artwork downloads are off.
                    allowCategoryDownload: true,
                    mameMappings: config.mameMappings,
                    gunCalibration: config.gunCalibration,
                    gameMappings: gameMappings,
                    reaperBindings: config.reaperBindings,
                    mamePortOverrides: config.mamePortOverrides,
                    manualMedia: manualMedia,
                    resuming: suspension.games,
                    mameSuspendScripting: suspension.mameScripting,
                    padLayouts: padLayouts,
                    pickedConsoles: consoleEmulators.pickedConsoles(for: $0.id)
                )
            )
        }
    }

    /// Every console a configured emulator can produce, so the sidebar lists
    /// set-up consoles even before any games scan for them.
    private func configuredConsoles() -> [ConsoleCatalog.Console] {
        config.emulators.flatMap { emulator in
            ConsoleCatalog.configuredConsoles(
                emulatorID: emulator.id,
                softwareListMachines: emulator.mediaDirectories.compactMap(\.group),
                hasArcadeDirectories: emulator.mediaDirectories.contains { $0.group == nil }
            )
        }
    }

    /// The scan and metadata progress both library screens show. The
    /// media walk is reported from the library's own scanning flag; the
    /// metadata services report the per-game work.
    private func makeScanProgress(observing library: GameLibrary) -> LibraryScanProgressImpl {
        let progress = LibraryScanProgressImpl()
        library.addObserver { [weak library, weak progress] in
            guard let library else { return }
            progress?.setScanningFiles(library.isScanning)
        }
        return progress
    }

    private func makeVolumePrompt(library: GameLibrary) -> LibraryVolumePrompt {
        let currentConfig = hooks.currentConfig
        return LibraryVolumePrompt(library: library, paths: config.paths) {
            currentConfig()?.emulators ?? []
        }
    }

    // MARK: - Guns

    private func makeCursors() -> MultiCursorController {
        MultiCursorController(
            playerStore: GunPlayerStore(directory: config.paths.supportDirectory),
            pinSystemCursor: config.pinSystemCursor,
            ignoreRealGunPIDs: config.gunDaemonEnabled
        )
    }

    private struct GunPipeline {
        let daemon: GunDaemonClient?
        let watchdogStatus: GunWatchdogStatus?
    }

    private func startGunPipeline() -> GunPipeline {
        // Mirror the explicit cursor-control opt-in into the flag file the
        // gun watchdog daemon watches. The daemon allows the gunwarp cursor
        // tool only while this is on AND a gun is plugged in.
        GunCursorFlagStore.sync(enabled: config.gunDaemonEnabled && config.gunCursorEnabled)
        guard config.gunDaemonEnabled else {
            return GunPipeline(daemon: nil, watchdogStatus: nil)
        }
        // Virtual-HID pipeline: the MamerGunHID extension claims the real
        // guns and publishes virtual devices in their place.
        let daemon = GunDaemonClient()
        daemon.start()
        // The watchdog daemon kills the scratch gunwarp cursor tool the
        // moment the opt-in is off or the last gun is unplugged.
        let watchdogStatus = watchdog.registerIfNeeded()
        return GunPipeline(daemon: daemon, watchdogStatus: watchdogStatus)
    }

    /// Idle gun LED display: the side LEDs show the gun's player number, and
    /// every trigger pull replays the fire command (animation + back to the
    /// player count). Games and calibration suspend it so their own feedback
    /// owns the serial ports. Player assignment is product identity
    /// (0x5750 -> P1), the same rule as the dext slot map.
    private func makeGunSerial(feedingFrom cursors: MultiCursorController) -> GunSerialController {
        let gunSerial = GunSerialController(
            playerForPID: { pid in GunModel.productPlayer(pid: pid) }
        )
        cursors.onGunAttached = { gunSerial.gunAttached($0) }
        cursors.onGunDetached = { gunSerial.gunDetached($0) }
        cursors.onGunTriggerPressed = { gunSerial.triggerPulled($0) }
        return gunSerial
    }

    // MARK: - Windows

    private func makeLibraryController(
        library: GameLibrary,
        padLayouts: PadLayoutPresenter,
        stores: Stores,
        metadata: MetadataServices,
        launchService: GameLaunchService,
        scanProgress: LibraryScanProgress
    ) -> LibraryViewController {
        let libraryController = LibraryViewController(
            library: library,
            favorites: stores.favorites,
            artworkLoader: metadata.loader,
            metadataEditor: metadata,
            gameMappings: stores.gameMappings,
            systemMappings: config.mameMappings ?? MAMEMappingConfig(),
            globalPorts: config.mamePortOverrides,
            padLayouts: padLayouts,
            scanProgress: scanProgress
        )
        libraryController.tileCaptions = config.gameTileCaptions
        libraryController.onLaunch = { [weak launchService] game, lightGuns in
            _ = launchService?.launch(game, lightGuns: lightGuns, context: .desktop)
        }
        let toggleCabinet = hooks.toggleCabinet
        libraryController.onCabinetToggle = { toggleCabinet() }
        return libraryController
    }

    private func makeMainWindow(_ libraryController: LibraryViewController) -> MainWindowController {
        let main = MainWindowController(libraryVC: libraryController)
        let toggleCabinet = hooks.toggleCabinet
        main.onCabinetToggle = { toggleCabinet() }
        return main
    }

    private func makeCabinet(
        library: GameLibrary,
        favorites: FavoriteStore,
        metadata: MetadataServices,
        launchService: GameLaunchService,
        cursors: MultiCursorController,
        mainWindowController: MainWindowController,
        scanProgress: LibraryScanProgress
    ) -> CabinetWindowController {
        let toggleSindenMode = hooks.toggleSindenMode
        let cabinet = CabinetWindowController(
            library: library,
            favorites: favorites,
            artworkLoader: metadata.loader,
            launchService: launchService,
            cursors: cursors,
            screenIndex: config.cabinetScreenIndex,
            mameDirectory: mameDirectory(),
            manualSindenBorderToggle: { toggleSindenMode() },
            gunDaemonEnabled: config.gunDaemonEnabled,
            gunCalibration: config.gunCalibration,
            controlChoices: controlChoices.visible(hiding: config.hiddenControlChoiceIDs),
            tileCaptions: config.gameTileCaptions,
            scanProgress: scanProgress
        )
        // Cabinet mode is the only window on screen, and the memory is
        // left set when Mamer quits from it, so the next launch returns
        // straight to the cabinet.
        let isolation = CabinetWindowIsolation()
        let memory = cabinetMemory
        cabinet.onEnter = { [weak cabinet] in
            memory.wasActive = true
            isolation.hideAll(except: cabinet?.window)
        }
        cabinet.onExit = { [weak mainWindowController] in
            memory.wasActive = false
            isolation.restore()
            mainWindowController?.window?.makeKeyAndOrderFront(nil)
        }
        return cabinet
    }

    private func emulatorExecutables() -> [String: URL] {
        Dictionary(
            config.availableEmulators().map {
                ($0.id, URL(fileURLWithPath: ($0.executable as NSString).expandingTildeInPath))
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// MAME executable directory, when a MAME provider is configured. Used
    /// for MAME-side assets like the cabinet bezel image.
    private func mameDirectory() -> URL? {
        config.availableEmulators()
            .first { $0.id == "mame" }
            .map { URL(fileURLWithPath: $0.executable).deletingLastPathComponent() }
    }
}
