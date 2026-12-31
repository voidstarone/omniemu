import HIDAccess
import AppKit
import GunCalibrationLib
import GunWatchdogLib
import PlayerControl

/// Everything the app builds once setup is complete. Exists only after
/// launch, so nothing can reach a collaborator before it is built.
struct LaunchServices {
    /// The data folders every store here was opened from.
    let paths: AppPaths
    let host: HostServices
    let library: GameLibrary
    /// Rebuilds the library's sources when their settings change.
    let librarySources: LibrarySourcesFactory
    let metadata: MetadataServices
    let launchService: GameLaunchService
    let cursors: MultiCursorController
    let gunPipeline: GunPipeline
    let mameSuspension: MAMESuspendBackendImpl
    let gunSerial: GunSerialController
    let libraryController: LibraryViewController
    let mainWindowController: MainWindowController
    let cabinetController: CabinetWindowController
    let gameSession: GameSessionCoordinator
    let gameOverlay: GameOverlayCoordinator
    let aimCalibration: AimCalibrationFlow
    let volumePrompt: LibraryVolumePrompt
    /// Opens the pad layout editor, for Preferences.
    let padLayouts: PadLayoutPresenter
    /// Takes in BIOS files, for the library and Preferences alike.
    let platformBIOS: PlatformBIOSInstallerImpl
    /// Shows the library on TVs, while the user wants that.
    let tvLibrary: TVLibraryService
    let padRoute: PadRouting
    let coinPrice: CoinPriceTag

    /// Never leave an emulator running after OmniEmu quits. Querying the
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

    /// Ends services that others replace while the app runs on.
    @MainActor
    func retire() {
        library.cancelScan()
        gameOverlay.shutdown()
        tvLibrary.setEnabled(false)
        cursors.stop()
        gunSerial.shutdown()
        tearDownControllers()
        mainWindowController.window?.orderOut(nil)
    }
}

/// Composition root: builds `LaunchServices` from the config in named
/// steps, in the order their side effects must happen (the gun pipeline
/// before the cursors start, windows last). Showing the windows and the first scan are the caller's next
/// step.
@MainActor
struct LaunchServicesFactory {
    /// What the services ask of the app once running.
    struct Hooks {
        /// The current config (Preferences can replace it after launch).
        let currentConfig: @MainActor () -> AppConfig?
        /// Saves a config the library changed and takes it over.
        let changeConfig: @MainActor (AppConfig) -> Void
        /// Cabinet toggle from the library window and its toolbar.
        let toggleCabinet: @MainActor () -> Void
        /// Cabinet-mode Sinden toggle; returns the new state.
        let toggleSindenMode: @MainActor () -> Bool?
        /// Opens Preferences where a console's emulator is chosen.
        let showEmulator: @MainActor (_ consoleKey: String) -> Void
        let aimCalibration: AimCalibrationFlow.Hooks
    }

    let host: HostServices
    let config: AppConfig
    let sinden: SindenModeCoordinator
    let watchdog: GunWatchdogService
    let aimCorrectionSync: GunAimCorrectionSyncing
    let controlChoices: ControlChoiceCatalog
    let cabinetMemory: CabinetModeMemory
    let features: FeatureFollowing
    /// Outlives these services: its copies are kept until OmniEmu quits.
    let localGames: LocalGameStoring
    let libretroCores: LibretroCoreStore
    let hooks: Hooks

    func make() -> LaunchServices {
        let stores = makeStores()
        let suspension = makeSuspension()
        let tvPads = TVLentPadsImpl(sleep: { try? await Task.sleep(for: $0) })
        let padFinder = KeyboardPadFinderImpl(pads: MousePadFinderImpl(pads: GameCubePadFinderImpl(pads: PadFinderImpl(
            runner: host.processes, fs: files, helper: padLister,
            systemPads: host.devices.hidPads, environment: host.padListerEnvironment
        ), devices: host.devices.inputs)), keyboards: host.devices.keyboards)
        let coinPrice = CoinPriceTag(price: host.coinPricing.price(for: config.coinPrice))
        let librarySources = LibrarySourcesFactory(
            host: host,
            gameMappings: stores.gameMappings,
            manualMedia: stores.manualMedia,
            padLayouts: PadLaunchLayoutsImpl(store: stores.padLayouts, finder: padFinder),
            resuming: suspension.games,
            mameScripting: suspension.mame,
            libretroCores: libretroCores,
            coinPrice: coinPrice
        )
        let library = makeLibrary(stores, sources: librarySources.make(for: config))
        CoreArrivalsImpl(cores: libretroCores, systems: LibretroSystem.all.filter(\.isArcade)) { [weak library] in
            library?.scan(consoleKey: $0)
        }.watch()
        let scanProgress = makeScanProgress(observing: library)
        let http = LocalMediaHTTPClient(remote: host.network, fs: files, discFiles: host.gameFiles.discs)
        let sources = host.metadataSources(cacheDirectory: config.paths.cacheDirectory)
        let metadata = MetadataServicesFactory(
            infoOverrides: stores.infoOverrides,
            fetchedMetadata: stores.fetchedMetadata,
            http: http,
            sources: sources,
            fs: files,
            notifications: desktop.notifications,
            makeMatchSearch: { [host, http] config in
                MatchSearchCatalog.standard(
                    config: config, http: http, downloader: host.network, extractor: host.zips, fs: host.files,
                    dosEvidence: host.gameFiles.dosEvidence, clock: host.clock
                )
            },
            progress: scanProgress
        ).make(config: config)
        library.shownConsoles = config.shownConsoles
        // Artwork first: the stores' changes make the screens look for it.
        library.dataCarriers = [
            metadata, stores.favorites, stores.playHistory, stores.infoOverrides, stores.fetchedMetadata, stores.padLayouts,
        ]
        let gameVolumes = GameVolumeCheckImpl(disk: files, makeTracker: makeVolumeTracker())
        let launchService = GameLaunchService(
            library: library,
            linkedPlay: stores.infoOverrides,
            volumes: gameVolumes,
            localGames: localGames,
            tidyFolders: TidyGameFolderImpl(disk: files),
            copiesToLocal: { [currentConfig = hooks.currentConfig, infoOverrides = stores.infoOverrides] game in
                let own = infoOverrides.overrides(for: game.id).copiesToLocal
                return currentConfig()?.copiesRemoteGame(ofConsole: game.consoleKey, own: own) ?? own ?? false
            },
            readsOwnFolder: { $0.consoleKey == "ps3" }
        )

        let cursors = makeCursors()
        let gunPipeline = startGunPipeline()
        cursors.start()
        let gunSerial = makeGunSerial(feedingFrom: cursors)

        let padLayouts = PadLayoutPresenter(
            store: stores.padLayouts,
            finder: padFinder,
            watcher: JoystickWatcherImpl(fs: files, helper: padLister, environment: host.padListerEnvironment),
            tvPads: tvPads,
            executables: config.availableExecutables(fs: files).mapValues(\.path),
            consoleNames: consoleNames,
            emulatorSelection: config.emulatorSelection,
            paneServices: controlsPaneServices(tvPads: tvPads)
        )
        features.follow(.lightGuns, as: padLayouts) { [weak padLayouts] in padLayouts?.offersLightGuns = $0 }
        let pictures = GamePictureLibrary(finder: metadata, paths: config.paths, fs: files)
        let boxStills = BoxStillsImpl()
        let platformBIOS = makePlatformBIOS()
        let playerSetup = makePlayerSetup(bios: platformBIOS)
        let consoleIcons = ConsoleIconLoaderImpl(bundle: host.bundle, files: files)
        let home = makeHome(
            metadata: metadata, pictures: pictures, boxStills: boxStills, history: stores.playHistory,
            suspendedGames: suspension.store, setupPrompts: ConsoleSetupPrompts(setup: playerSetup, icons: consoleIcons)
        )
        let libraryController = makeLibraryController(
            library: library,
            padLayouts: padLayouts,
            stores: stores,
            metadata: metadata,
            launchService: launchService,
            home: home,
            consoles: makeConsoles(history: stores.playHistory, setup: playerSetup, icons: consoleIcons),
            scanProgress: scanProgress
        )
        let mainWindowController = makeMainWindow(libraryController)
        libraryController.dropImporter = makeDropImporter(library: library, controller: libraryController, window: mainWindowController)
        libraryController.gameRemover = GameRemovalCoordinator(
            library: library, deleter: GameFileDeleterImpl(files: files), prompts: GameRemovalPromptsImpl()
        )
        let padRoute = PadRouteImpl(player: host.playerWindows)
        let homeButton = SharedHomeButton(monitor: CombinedHomeButtonMonitorImpl(
            monitors: [
                HIDHomeButtonMonitorImpl(access: .live(HIDHomeButtonMonitorImpl.matches)),
                GameControllerHomeButtonMonitorImpl(notifications: desktop.notifications),
            ],
            clock: desktop.clock
        ))
        let cabinetController = makeCabinet(
            padRoute: padRoute,
            library: library,
            favorites: stores.favorites,
            metadata: metadata,
            launchService: launchService,
            cursors: cursors,
            mainWindowController: mainWindowController,
            scanProgress: scanProgress
        )

        let gameOverlay = GameOverlayCoordinator(
            display: GameOverlayPanelController(
                artworkLoader: metadata.loader,
                placing: GameOverlayPlacingImpl(
                    windows: host.playerWindows, screenFrame: { GameOverlayPlacingImpl.frameOfScreen(showing: $0) }
                ),
                pictures: StatePictureLoaderImpl(files: files), clock: host.clock
            ),
            menuShortcuts: host.menuShortcuts(for: config),
            suspension: suspension.games,
            controls: LibretroGameControlImpl(states: host.playerWindows, sender: PlayerCommandSenderImpl(center: host.desktop.helperSignals)),
            hotKey: ShiftTabHotKeyImpl(),
            homeButton: homeButton.monitor { padRoute.place == .mac },
            gamepad: PollingGameOverlayGamepadInputImpl(
                source: RoutedGamepadSource(MFiGamepadSource(notifications: desktop.notifications)) { padRoute.place == .mac }
            ),
            frontmostApp: GameWindowFrontmostAppObserverImpl(
                apps: desktop.frontmostApp, windows: host.playerWindows, ownPID: host.processID
            ),
            process: SignalGameProcessPausingImpl(),
            keySender: CGEventKeySenderImpl(),
            ownPID: host.processID,
            schedule: { delay, work in
                Task {
                    try? await Task.sleep(for: .seconds(delay))
                    work()
                }
            },
            clock: host.clock,
            quitGame: { [weak launchService] in launchService?.terminateRunningGames() }
        )
        let tvPlayer = TVPlayer(launchService: launchService)
        let gameSession = GameSessionCoordinator(
            aimCorrectionSync: aimCorrectionSync,
            currentConfig: hooks.currentConfig,
            gunSerial: gunSerial,
            sinden: sinden,
            overlay: gameOverlay,
            mainWindowController: mainWindowController,
            cabinetController: cabinetController,
            history: stores.playHistory,
            memory: GameMemoryReliefImpl(
                screens: [libraryController, cabinetController],
                caches: [metadata.loader, pictures, boxStills] + sources.caches,
                sleep: { try await Task.sleep(for: $0) },
                notifications: desktop.notifications
            ),
            playerWindows: host.playerWindows,
            tv: tvPlayer,
            pads: padRoute,
            coinCounter: ArcadeCoinStoreImpl(paths: config.paths, fs: files),
            app: desktop.app,
            missingVolumes: MissingVolumeFlow(
                alerts: MissingVolumeAlertsImpl(window: { [weak mainWindowController] in mainWindowController?.window }),
                connector: NetFSShareConnectorImpl(),
                volumes: gameVolumes,
                // After the game, which needs the share for itself.
                volumeConnected: { [weak library, weak launchService] in
                    launchService?.whenIdle { library?.scan() }
                }
            ),
            showEmulator: hooks.showEmulator
        )
        gameSession.attach(to: launchService)

        return LaunchServices(
            paths: config.paths,
            host: host,
            library: library,
            librarySources: librarySources,
            metadata: metadata,
            launchService: launchService,
            cursors: cursors,
            gunPipeline: gunPipeline,
            mameSuspension: suspension.mame,
            gunSerial: gunSerial,
            libraryController: libraryController,
            mainWindowController: mainWindowController,
            cabinetController: cabinetController,
            gameSession: gameSession,
            gameOverlay: gameOverlay,
            aimCalibration: AimCalibrationFlow(
                cursors: cursors, gunSerial: gunSerial, hooks: hooks.aimCalibration, app: desktop.app,
                makeCursorVisibility: { CursorVisibilityImpl() }, save: { [files] in try $0.save(fs: files) }
            ),
            volumePrompt: makeVolumePrompt(library: library),
            padLayouts: padLayouts,
            platformBIOS: platformBIOS,
            tvLibrary: makeTVLibrary(
                library: library, home: home.model, launchService: launchService, player: tvPlayer, layouts: stores.padLayouts, window: mainWindowController,
                pads: TVPadsImpl(
                    route: padRoute,
                    source: MFiGamepadSource(notifications: desktop.notifications, sticksAreDpad: true),
                    homeButton: homeButton.monitor { padRoute.place == .tv },
                    lending: tvPads,
                    clock: desktop.clock, sleep: { try? await Task.sleep(for: $0) }
                )
            ),
            padRoute: padRoute,
            coinPrice: coinPrice
        )
    }

    private func makeTVLibrary(
        library: GameLibrary, home: HomeModel, launchService: GameLaunchService, player: TVPlaying,
        layouts: GunLayoutEditing, window: MainWindowController, pads: TVPadsAnswering
    ) -> TVLibraryService {
        TVLibraryService(
            server: TVServerImpl(beacon: TVBeaconImpl(mac: TVMac(defaults: desktop.defaults, name: .live()))),
            approval: TVApprovalImpl(
                defaults: desktop.defaults,
                prompt: TVApprovalPromptImpl(app: .shared) { [weak window] in
                    window?.showWindow(nil)
                    return window?.window
                }
            ),
            source: TVLibraryService.Source(
                games: { [weak library, weak launchService] in
                    library?.shownEntries.filter { !$0.isBios && $0.available && launchService?.canStream($0) == true } ?? []
                },
                lastPlayed: { home.history.lastPlayed },
                summary: { home.summary(of: $0) },
                continuesSavedPlace: { home.continuesSavedPlace($0) }
            ),
            pictures: TVPicturesImpl(model: home),
            boxes: TVBoxesImpl(model: home),
            player: player,
            menu: TVGameMenuImpl(
                playing: player, states: host.playerWindows, player: host.playerWindows, layouts: layouts,
                controls: host.playerWindows,
                settings: [TVScreensSetting(), TVPictureSetting(), TVPerformanceSetting(), TVControllerSettings(), TVForceFeedbackSetting(), TVVibrationSetting()],
                sleep: { try? await Task.sleep(for: $0) }
            ),
            pads: pads
        )
    }

    private var files: HostFileSystem { host.files }
    private var desktop: DesktopServices { host.desktop }
    private var consoleNames: ConsoleNames { host.consoleNaming.names(for: config) }
    private func controlsPaneServices(tvPads: TVPadReading) -> ControlsPaneServices {
        ControlsPaneServices(
            makePadMonitor: {
                JoinedPadPressMonitorImpl([
                    PadPressMonitorImpl(), GameCubePressMonitorImpl(access: .live(GameCubeAdapter.matches)),
                    TVPadPressMonitorImpl(tv: tvPads),
                ])
            },
            makeGunMonitor: { GunPressMonitorImpl(access: .live(GunPressMonitorImpl.matches)) },
            makeMouseCapture: { MouseCaptureImpl() },
            makeJoystickObserver: {
                JoinedConnectionObserverImpl([
                    HIDDeviceMonitorImpl(matching: .playable + GameCubeAdapter.matches, on: CFRunLoopGetMain()),
                    TVPadConnectionObserverImpl(tv: tvPads),
                ])
            },
            mice: host.devices.mice,
            captureDevices: host.devices.captureDevices,
            bluetoothNames: host.devices.bluetoothNames,
            keyNames: KeyNamingImpl(),
            accessibility: desktop.accessibility,
            links: desktop.links,
            notifications: desktop.notifications,
            defaults: desktop.defaults,
            resources: host.bundle
        )
    }

    private var padLister: URL? { host.helpers?.appendingPathComponent("pad-lister") }

    // MARK: - Library

    private struct Stores {
        let favorites: FavoriteStore
        /// Written when a game starts, read by the Home view.
        let playHistory: PlayHistoryStore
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
        /// Games taken out of the library whose files stayed.
        let removedGames: RemovedGameStore
        /// Players' pads and button layouts: edited in Preferences and Get
        /// Info, read by the providers at launch.
        let padLayouts: PadLayoutStore
    }

    private func makeStores() -> Stores {
        let favorites = FavoriteStore(paths: config.paths, fs: files)
        let infoOverrides = GameInfoOverridesStore(paths: config.paths, fs: files)
        let gameMappings = MAMEGameMappingStore(paths: config.paths, fs: files)
        return Stores(
            favorites: favorites,
            playHistory: PlayHistoryStore(paths: config.paths, fs: files, clock: host.clock),
            infoOverrides: infoOverrides,
            fetchedMetadata: FetchedMetadataStore(paths: config.paths, fs: files),
            gameMappings: gameMappings,
            manualMedia: ManualMediaStore(paths: config.paths, fs: files),
            removedGames: RemovedGameStore(paths: config.paths, fs: files),
            padLayouts: PadLayoutStore(paths: config.paths, fs: files)
        )
    }

    /// Saving a game's place on the way out, and continuing from it.
    private struct Suspension {
        let games: GameSuspensionImpl
        let store: SuspendedGameStore
        let mame: MAMESuspendBackendImpl
    }

    private func makeSuspension() -> Suspension {
        let settings = TemporaryEmulatorSettings(paths: config.paths, fs: files)
        // Left over when OmniEmu last quit before its game did.
        settings.restore()
        let finder = SavedStateFinderImpl(files: files)
        var backends: [String: GameSuspendBackend] = [:]
        for backend in EmulatorBackend.all {
            guard let format = backend.resumeState else { continue }
            backends[backend.id] = SettingsSuspendBackendImpl(
                format: format, temporarySettings: settings, support: files.applicationSupportDirectory,
                fs: files, finder: finder, quitter: EmulatorQuitterImpl()
            )
        }
        // Nothing uses the stand-in: without MAME there are no MAME games.
        let mame = MAMESuspendBackendImpl(
            executable: config.availableExecutables(fs: files)[BackendID.mame] ?? URL(fileURLWithPath: "/"),
            fs: files,
            finder: finder
        )
        backends[BackendID.mame] = mame
        backends[BackendID.libretro] = LibretroSuspendBackendImpl(
            folders: LibretroPlayerFolders(paths: config.paths), sender: PlayerCommandSenderImpl(center: host.desktop.helperSignals), finder: finder
        )
        let store = SuspendedGameStore(paths: config.paths, fs: files)
        return Suspension(
            games: GameSuspensionImpl(backends: backends, store: store),
            store: store,
            mame: mame
        )
    }

    private func makeLibrary(_ stores: Stores, sources: LibrarySources) -> GameLibrary {
        GameLibrary(
            providers: sources.providers,
            favorites: stores.favorites,
            infoOverrides: stores.infoOverrides,
            fetchedMetadata: stores.fetchedMetadata,
            manualMedia: stores.manualMedia,
            removedGames: stores.removedGames,
            repository: makeLibraryRepository(),
            fs: files,
            configuredConsoles: sources.configuredConsoles,
            consoleEmulators: sources.consoleEmulators,
            consoleNames: consoleNames
        )
    }

    private func makeLibraryRepository() -> LibraryRepository {
        let fs = files
        let repository = SQLiteLibraryRepository.openOrRecover(at: config.paths.libraryDatabase, fs: fs, clock: host.clock)
        LibraryRepositoryMigration.importLegacy(
            from: JSONLibraryRepository(fileURL: config.paths.legacyLibraryCache, fs: fs),
            into: repository,
            fs: fs
        )
        return repository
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

    private func makeVolumeTracker() -> @Sendable () -> LibraryVolumeTracker {
        { [files, paths = config.paths, clock = host.clock] in LibraryVolumeTracker(paths: paths, fs: files, clock: clock) }
    }

    private func makeVolumePrompt(library: GameLibrary) -> LibraryVolumePrompt {
        let currentConfig = hooks.currentConfig
        return LibraryVolumePrompt(
            library: library,
            survey: LibraryVolumeSurvey(
                disk: files, classifier: { VolumeInspector.classify($0) },
                makeTracker: makeVolumeTracker()
            )
        ) {
            currentConfig()?.emulatorsWithPlatformFolders ?? []
        }
    }

    // MARK: - Guns

    private func makeCursors() -> MultiCursorController {
        MultiCursorController(
            deviceTracker: CursorDeviceTracker(
                access: .live([.genericDesktop]),
                permission: InputMonitoringPermissionImpl(),
                axisPoller: AxisPollerImpl(rateHz: AxisPollerImpl.gunRateHz),
                cursorPinner: SystemCursorPinnerImpl(
                    currentCursorLocation: { CGEvent(source: nil)?.location },
                    primaryScreenFrame: { NSScreen.screens.first?.frame },
                    warp: { CGWarpMouseCursorPosition($0) }
                ),
                pinSystemCursor: config.pinsSystemCursor,
                ignoreRealGunPIDs: config.usesGunDriver,
                classifier: GunPlayerClassifier(
                    store: GunPlayerStore(directory: config.paths.supportDirectory, fileSystem: files, log: { NSLog("%@", $0) })
                ),
                clock: desktop.clock
            ),
            systemTracker: SystemCursorTracker()
        )
    }

    private func startGunPipeline() -> GunPipeline {
        // Mirror the explicit cursor-control opt-in into the flag file the
        // gun watchdog daemon watches. The daemon allows the gunwarp cursor
        // tool only while this is on AND a gun is plugged in.
        GunCursorFlagStore(files: files).sync(enabled: config.gunsMoveSystemCursor)
        let pipeline = GunPipeline(watchdog: watchdog, makeDriver: { [bundle = host.bundle] in GunDaemonClient(bundle: bundle) })
        pipeline.setEnabled(config.usesGunDriver)
        return pipeline
    }

    /// Idle gun LED display: the side LEDs show the gun's player number, and
    /// every trigger pull replays the fire command (animation + back to the
    /// player count). Games and calibration suspend it so their own feedback
    /// owns the serial ports. Player assignment is product identity
    /// (0x5750 -> P1), the same rule as the dext slot map.
    private func makeGunSerial(feedingFrom cursors: MultiCursorController) -> GunSerialController {
        let queue = DispatchQueue(label: "omniemu.gun")
        let gunSerial = GunSerialController(
            scanner: host.devices.serialPorts,
            playerForPID: { pid in GunModel.productPlayer(pid: pid) },
            makeSerial: host.devices.makeSerialPort,
            queue: queue,
            log: { NSLog("%@", $0) }
        )
        gunSerial.start { queue.asyncAfter(deadline: .now() + $0, execute: $1) }
        features.follow(.lightGuns, as: cursors) { [weak cursors] isOn in
            cursors?.onGunAttached = isOn ? { gunSerial.gunAttached($0) } : nil
            cursors?.onGunDetached = isOn ? { gunSerial.gunDetached($0) } : nil
            cursors?.onGunTriggerPressed = isOn ? { gunSerial.triggerPulled($0) } : nil
        }
        return gunSerial
    }

    // MARK: - Windows

    private func makeLibraryController(
        library: GameLibrary,
        padLayouts: PadLayoutPresenter,
        stores: Stores,
        metadata: MetadataServices,
        launchService: GameLaunchService,
        home: HomeViewController,
        consoles: ConsoleBrowser,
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
            fileRevealer: desktop.fileRevealer(files),
            isRemoteGame: { [files] in VolumeInspector.isNetwork(GameFileSet.file(opening: $0, on: files)) },
            scanProgress: scanProgress,
            home: home,
            consoles: consoles,
            viewModeMemory: LibraryViewModeMemoryImpl(defaults: desktop.defaults),
            accessibility: desktop.accessibility,
            links: desktop.links,
            files: files,
            notifications: desktop.notifications
        )
        libraryController.launchesGamesDirectly = config.launchesGamesDirectly
        libraryController.showsBoxesIn3D = config.showsBoxesIn3D
        libraryController.hiddenFilters = SidebarFilter.set(ids: config.hiddenSidebarFilterIDs)
        libraryController.tileCaptions = config.gameTileCaptions
        libraryController.copiesRemoteGames = { [currentConfig = hooks.currentConfig] in
            currentConfig()?.copiesRemoteGames(ofConsole: $0) ?? false
        }
        libraryController.needsLocalGames = { [currentConfig = hooks.currentConfig] in
            currentConfig()?.needsLocalGames(ofConsole: $0) ?? false
        }
        libraryController.onLaunch = { [weak launchService] game, lightGuns in
            _ = launchService?.launch(game, lightGuns: lightGuns, context: .desktop)
        }
        let toggleCabinet = hooks.toggleCabinet
        libraryController.onCabinetToggle = { toggleCabinet() }
        features.follow(.cabinetMode, as: libraryController) { [weak libraryController] in
            libraryController?.offersCabinetMode = $0
        }
        return libraryController
    }

    private func makeHome(
        metadata: MetadataServices, pictures: GamePictureLibrary, boxStills: BoxStills, history: PlayHistoryReading,
        suspendedGames: SuspendedGameStore, setupPrompts: ConsoleSetupPrompts
    ) -> HomeViewController {
        let model = HomeModel(
            artwork: metadata.loader,
            pictures: pictures,
            boxStills: boxStills,
            boxScans: metadata,
            setupPrompts: setupPrompts,
            history: history,
            info: { [weak metadata] in metadata?.fetchedInfo(for: $0) ?? GameMetadata() },
            hasSavedPlace: { suspendedGames.state(for: $0.savedPlaceID) != nil },
            accessibility: desktop.accessibility,
            outlook: GameOutlookReaderImpl(chip: host.chip, files: files) { [bundle = host.bundle] in
                bundle.url(forResource: $0.resource, withExtension: "tsv")
            }
        )
        return HomeViewController(model: model, history: history)
    }

    private func makePlatformBIOS() -> PlatformBIOSInstallerImpl {
        PlatformBIOSInstallerImpl(
            firmware: ConsoleFirmwareStoreImpl(
                player: LibretroFirmwareStoreImpl(directory: LibretroPlayerFolders(paths: config.paths).system, files: files),
                support: ConsoleSupportStoreImpl(storage: config.storage, files: files)
            )
        )
    }

    private func makePlayerSetup(bios: PlatformBIOSLoading) -> ConsolePlayerSetup {
        let folders = LibretroPlayerFolders(paths: config.paths)
        return ConsolePlayerSetupImpl(
            cores: libretroCores,
            isCoreInstalled: { [files, cores = folders.cores] in
                files.fileExists(atPath: cores.appendingPathComponent($0.fileName, isDirectory: false).path)
            },
            bios: bios,
            platforms: BuiltInPlayerChooserImpl(
                application: host.bundle.bundleURL, currentConfig: hooks.currentConfig, applyConfig: hooks.changeConfig
            ),
            chooseBIOS: { BIOSOpenPanel.choose(message: $0) },
            openSettings: hooks.showEmulator
        )
    }

    private func makeConsoles(
        history: PlayHistoryReading, setup: ConsolePlayerSetup, icons: ConsoleIconLoading
    ) -> ConsoleBrowser {
        ConsoleBrowser(
            memory: ConsoleBrowserMemoryImpl(defaults: desktop.defaults), history: history,
            icons: icons, setup: setup,
            supported: LibretroSystem.all.map(\.console)
        )
    }

    private func makeDropImporter(
        library: GameLibrary, controller: LibraryViewController, window: MainWindowController
    ) -> DropImporting {
        let files = files
        let storage = config.storage
        let playerFolder = LibretroPlayerFolders(paths: config.paths).system
        let support = ConsoleSupportStoreImpl(storage: storage, files: files)
        let player = LibretroFirmwareStoreImpl(directory: playerFolder, files: files)
        let sets = ArcadeSetNamesImpl(
            cacheDirectory: config.paths.cacheDirectory,
            neoGeoTable: host.bundle.url(forResource: "neogeo-sets", withExtension: "tsv"), files: files
        )
        let arcade = MAMEBIOSProviderImpl(
            support: support, recognizer: player, isNeoGeoSet: { sets.isNeoGeoSet($0) }, files: files
        )
        var bios: [String: BIOSProviding] = [
            BackendID.libretro: AnyBIOSProviderImpl(providers: [
                PlayerBIOSProviderImpl(firmware: ConsoleFirmwareStoreImpl(player: player, support: support)), arcade,
            ]),
            BackendID.mame: arcade,
        ]
        for backend in EmulatorBackend.all {
            guard let place = backend.biosFolder else { continue }
            bios[backend.id] = EmulatorBIOSProviderImpl(
                place: place, applicationSupport: files.applicationSupportDirectory, support: support, recognizer: player,
                playerFolder: playerFolder, files: files
            )
        }
        let isRemote: @Sendable (URL) -> Bool = { VolumeInspector.isNetwork($0) }
        let coordinator = GameImportCoordinator(
            services: GameImportCoordinator.Services(
                analyzer: DropAnalyzerImpl(
                    detector: GameDetectorChainImpl.standard(readers: host.gameFiles, files: files, arcadeSets: sets),
                    firmware: player, sets: sets, files: files
                ),
                importer: GameImporterImpl(disk: files, freeSpace: LocalGameStoreImpl.availableSpace, isRemote: isRemote),
                destinations: ImportDestinationFinderImpl(files: files, isRemote: isRemote),
                bios: ConsoleBIOSManagerImpl(providers: bios),
                support: support
            ),
            prompts: GameImportPromptsImpl(window: { [weak window] in window?.window }),
            library: library,
            currentConfig: hooks.currentConfig,
            applyConfig: hooks.changeConfig
        )
        coordinator.onPackages = { [weak controller] in controller?.installPackages($0) }
        return coordinator
    }

    private func makeMainWindow(_ libraryController: LibraryViewController) -> MainWindowController {
        let main = MainWindowController(libraryVC: libraryController)
        let toggleCabinet = hooks.toggleCabinet
        main.onCabinetToggle = { toggleCabinet() }
        features.follow(.cabinetMode, as: main) { [weak main] in main?.offersCabinetMode = $0 }
        return main
    }

    private func makeCabinet(
        padRoute: PadRouting,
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
            mameDirectory: config.availableExecutables(fs: files)[BackendID.mame]?.deletingLastPathComponent(),
            manualSindenBorderToggle: { toggleSindenMode() },
            gunDaemonEnabled: config.usesGunDriver,
            gunCalibration: config.gunCalibration,
            controlChoices: controlChoices.visible(hiding: config.hiddenControlChoiceIDs),
            tileCaptions: config.gameTileCaptions,
            scanProgress: scanProgress,
            fs: files,
            app: desktop.app,
            accessibility: desktop.accessibility,
            notifications: desktop.notifications,
            clock: desktop.clock,
            menuBarHeight: desktop.menuBarHeight,
            propModels: SelectorPropModels(resources: host.bundle),
            gamepad: GamepadController(
                sources: [
                    HIDGamepadSource(access: .live([.genericDesktop])),
                    RoutedGamepadSource(MFiGamepadSource(notifications: desktop.notifications)) { padRoute.place == .mac },
                ]
            ),
            cursorVisibility: CursorVisibilityImpl()
        )
        // Cabinet mode is the only window on screen, and the memory is
        // left set when OmniEmu quits from it, so the next launch returns
        // straight to the cabinet.
        let isolation = CabinetWindowIsolation(visibleWindows: desktop.visibleWindows)
        let memory = cabinetMemory
        cabinet.onEnter = { [weak cabinet] in
            memory.wasActive = true
            isolation.hideAll(except: cabinet?.window)
        }
        cabinet.onExit = { [weak mainWindowController, weak launchService] in
            launchService?.cancelPreparation()
            memory.wasActive = false
            isolation.restore()
            mainWindowController?.window?.makeKeyAndOrderFront(nil)
        }
        features.follow(.cabinetMode, as: cabinet) { [weak cabinet] isOn in
            cabinet?.isOffered = isOn
            // Turned on again, it does not open by itself.
            if !isOn { memory.wasActive = false }
        }
        return cabinet
    }
}
