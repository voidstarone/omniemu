import HIDAccess
import AppKit
import PlayerControl
import GunCalibrationLib
import GunWatchdogLib
import SindenHelperLib

/// Builds what the app delegate runs, so that the delegate itself knows
/// only what the parts do.
@MainActor
protocol AppAssembling {
    var app: AppActivating { get }
    var aboutPanel: AboutPanelPresenting { get }
    var appearance: AppearanceSwitching { get }
    /// Nil for a build that does not update itself.
    var updates: (UpdateChecking & UpdatePreferences)? { get }
    /// Updates the cores, in every build of OmniEmu.
    var coreUpdates: CoreUpdateChecking { get }
    var cabinetMemory: CabinetModeMemory { get }
    /// Which features are on; set in the config file only.
    var features: FeatureReading & FeatureFollowing & FeatureSwitching { get }
    /// Whether the library shows on TVs.
    var tvSwitch: TVSwitch { get }
    /// What the Mac shows of games on the TV.
    var macView: MacViewChoosing { get }
    var gameFoldersNotice: NoGameFoldersNotice { get }
    var aimCorrectionSync: GunAimCorrectionSyncing { get }
    /// Reaches the on-gun calibration helper (spawned by Preferences) to
    /// make it quit with OmniEmu.
    var calibrationHelper: GunCalibrationCommandPosting { get }
    /// Docked controllers the cabinet's control selector and the Cabinet
    /// settings tab offer.
    var controlChoices: ControlChoiceCatalog { get }
    /// The emulators OmniEmu can set up itself.
    var emulatorInstallers: EmulatorInstallerCatalog { get }

    /// Shows the menu bar.
    var menuHost: MenuBarHosting { get }
    var links: LinkOpening { get }
    /// What the app kept under its old name; taken over before anything
    /// is loaded.
    var oldData: OldDataTakingOver { get }

    /// The saved config, or a fresh one from what is on this Mac.
    func loadConfig() -> AppConfig
    func save(_ config: AppConfig) throws
    /// Names the consoles as the user chose.
    func aboutCredits(for config: AppConfig) -> AboutCredits
    /// The config entry a copy OmniEmu set up starts with.
    func config(for installer: EmulatorInstaller) -> EmulatorConfig?
    /// Executables of the emulators that can run now, by backend id.
    func executables(of config: AppConfig) -> [String: URL]
    /// Tells the gun watchdog whether the gun cursor tool may run.
    func syncGunCursor(with config: AppConfig)

    func makeLocalGames() -> LocalGameStoring & LocalGameDisposing
    func makeSinden(status: SindenStatusDisplay) -> SindenModeCoordinator
    func makeRecoil(status: RecoilStatusDisplay, onSessionChanged: @escaping @MainActor (Bool) -> Void) -> RecoilCoordinator
    func makeSetupAssistant(
        config: AppConfig, onComplete: @escaping @MainActor (AppConfig) -> Void
    ) -> SetupAssistantWindowController
    func makeLaunchServices(
        config: AppConfig, sinden: SindenModeCoordinator, localGames: LocalGameStoring, hooks: LaunchServicesFactory.Hooks
    ) -> LaunchServices
    /// - Parameter accounts: The running services' sign-ins; nil before
    ///   there are any.
    func makePreferences(
        config: AppConfig,
        accounts: MetadataAccounts?,
        onApply: @escaping @MainActor (AppConfig) -> Void,
        onSyncMedia: @escaping @MainActor () -> Void
    ) -> PreferencesWindowController
    /// Lets Preferences act on the running services.
    func connect(_ preferences: PreferencesWindowController, to services: LaunchServices)
}

/// Composition root of the app, over the Mac it runs on.
@MainActor
final class AppAssemblerImpl: AppAssembling {
    let cabinetMemory: CabinetModeMemory
    let features: FeatureReading & FeatureFollowing & FeatureSwitching = FeatureTogglesImpl()
    let tvSwitch: TVSwitch
    let macView: MacViewChoosing
    let gameFoldersNotice: NoGameFoldersNotice
    let aimCorrectionSync: GunAimCorrectionSyncing = GunAimCorrectionSyncImpl(
        reports: HIDFeatureReportSenderImpl(), log: { NSLog("%@", $0) }
    )
    let calibrationHelper: GunCalibrationCommandPosting
    let controlChoices = ControlChoiceCatalog.standard
    let emulatorInstallers: EmulatorInstallerCatalog

    private let host: HostServices
    private let coreBuilds: CoreBuildCatalogImpl
    private let coreTiming = CoreReplacementTimingImpl()
    private var coreStores: [URL: LibretroCoreStore] = [:]
    private(set) lazy var coreUpdates: CoreUpdateChecking = CoreUpdaterImpl(
        cores: LibretroCoreID.downloadable,
        list: CoreBuildListFetcherImpl(http: host.network, reader: SignedCoreBuildListReader(publicKey: host.updateKey)),
        catalog: coreBuilds,
        timing: coreTiming,
        clock: ContinuousClock(),
        stores: { [weak self] in self.map { Array($0.coreStores.values) } ?? [] },
        checksAutomatically: { [weak self] in self?.updates?.checksAutomatically ?? true }
    )
    private let watchdog: GunWatchdogService = GunWatchdogServiceImpl(
        daemon: LaunchDaemonRegistrationImpl(plistName: GunWatchdogServiceImpl.plistName)
    )

    init(host: HostServices) {
        self.host = host
        coreBuilds = CoreBuildCatalogImpl(host: CoreHost(
            app: DottedVersion(host.appVersion), macOS: DottedVersion(host.macOSVersion), isAppleSilicon: LibretroCoreSource.omniEmu != nil
        ))
        emulatorInstallers = host.emulatorInstallers()
        cabinetMemory = CabinetModeMemoryImpl(defaults: host.desktop.defaults)
        tvSwitch = TVSwitchImpl(defaults: host.desktop.defaults)
        macView = MacViewChooserImpl(games: host.playerWindows, memory: DuplicateMemoryImpl(defaults: host.desktop.defaults))
        gameFoldersNotice = NoGameFoldersNotice(
            memory: NoGameFoldersMemoryImpl(defaults: host.desktop.defaults), prompt: NoGameFoldersPromptImpl()
        )
        calibrationHelper = GunCalibrationNotificationPoster(center: host.desktop.helperSignals)
    }

    var app: AppActivating { host.desktop.app }
    var aboutPanel: AboutPanelPresenting { host.desktop.aboutPanel }
    var appearance: AppearanceSwitching { host.desktop.appearance }
    var updates: (UpdateChecking & UpdatePreferences)? { host.desktop.updates }
    var menuHost: MenuBarHosting { host.desktop.menuHost }
    var links: LinkOpening { host.desktop.links }
    var oldData: OldDataTakingOver {
        OldDataTakeoverStep(adopter: OldNameTakeoverImpl(
            files: host.files,
            preferences: PreferenceDomainStoreImpl(defaults: host.desktop.defaults),
            credentials: KeychainCredentialStoreImpl(),
            isRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        ), notice: OldDataFailureNoticeImpl(), app: host.desktop.quitter)
    }
    private var home: URL { host.files.homeDirectory }
    /// The running OmniEmu.app.
    private var application: URL { host.bundle.bundleURL }

    // MARK: - Config

    func loadConfig() -> AppConfig {
        AppConfig.load(
            fs: host.files,
            paths: host.standardPaths,
            application: application,
            detectEmulators: { [home, application] in EmulatorDetector.detect(fs: $0, home: home, application: application) }
        )
    }

    func save(_ config: AppConfig) throws {
        try config.save(fs: host.files)
    }

    func aboutCredits(for config: AppConfig) -> AboutCredits {
        AboutCredits(consoleNames: host.consoleNaming.names(for: config))
    }

    func config(for installer: EmulatorInstaller) -> EmulatorConfig? {
        EmulatorBackend.backend(id: installer.backendID).flatMap {
            EmulatorDetector.config(for: $0, executable: installer.executable)
        }
    }

    func executables(of config: AppConfig) -> [String: URL] {
        config.availableExecutables(fs: host.files)
    }

    func syncGunCursor(with config: AppConfig) {
        GunCursorFlagStore(files: host.files).sync(enabled: config.gunsMoveSystemCursor)
    }

    // MARK: - Services

    /// Always on this Mac, wherever the user keeps OmniEmu's data folders.
    func makeLocalGames() -> LocalGameStoring & LocalGameDisposing {
        let paths = host.standardPaths
        return LocalGameStoreImpl(
            root: paths.cacheDirectory.appendingPathComponent("Local Games", isDirectory: true),
            recovered: paths.supportDirectory.appendingPathComponent("Recovered Game Files", isDirectory: true),
            disk: host.files,
            clock: host.clock,
            processID: host.processID,
            isRemote: VolumeInspector.isNetwork,
            freeSpace: LocalGameStoreImpl.availableSpace
        )
    }

    func makeSinden(status: SindenStatusDisplay) -> SindenModeCoordinator {
        SindenModeCoordinator(
            status: status,
            makeOverlay: { [host] thickness in
                SindenHelperClient(
                    thicknessFraction: thickness,
                    launcher: SindenHelperLauncherImpl(files: host.files, helpers: host.helpers),
                    poster: SindenNotificationPoster(center: host.desktop.helperSignals),
                    readiness: SindenReadyObserverImpl(center: host.desktop.helperSignals)
                )
            },
            save: { [host] in try $0.save(fs: host.files) }
        )
    }

    func makeRecoil(status: RecoilStatusDisplay, onSessionChanged: @escaping @MainActor (Bool) -> Void) -> RecoilCoordinator {
        RecoilCoordinator(
            status: status,
            makeService: { [host] in host.recoilService(config: $0, paths: $1, playerForPID: $2) },
            onSessionChanged: onSessionChanged
        )
    }

    func makeLaunchServices(
        config: AppConfig, sinden: SindenModeCoordinator, localGames: LocalGameStoring, hooks: LaunchServicesFactory.Hooks
    ) -> LaunchServices {
        LaunchServicesFactory(
            host: host,
            config: config,
            sinden: sinden,
            watchdog: watchdog,
            aimCorrectionSync: aimCorrectionSync,
            controlChoices: controlChoices,
            cabinetMemory: cabinetMemory,
            features: features,
            localGames: localGames,
            libretroCores: libretroCores(for: config),
            hooks: hooks
        ).make()
    }

    /// One store per folder, so the library knows of the downloads setup
    /// left running.
    private func libretroCores(for config: AppConfig) -> LibretroCoreStore {
        let folders = LibretroPlayerFolders(paths: config.paths)
        if let store = coreStores[folders.root] { return store }
        let store = LibretroCoreStoreImpl(
            folders: folders, files: host.files, downloader: host.network, extractor: host.zips,
            builds: coreBuilds, timing: coreTiming
        )
        coreStores[folders.root] = store
        return store
    }

    // MARK: - Windows

    func makeSetupAssistant(
        config: AppConfig, onComplete: @escaping @MainActor (AppConfig) -> Void
    ) -> SetupAssistantWindowController {
        SetupAssistantWindowController(
            config: config,
            fs: host.files,
            choices: SetupChoices(
                detect: { [host, home, application] in
                    EmulatorDetector.detect(fs: host.files, home: home, application: application)
                },
                installers: emulatorInstallers,
                cores: libretroCores(for: config),
                consoleNames: host.consoleNaming.names(for: config)
            ),
            lightGuns: features.isOn(.lightGuns) ? makeLightGunSetup() : nil,
            motion: .standard(isReduced: host.desktop.accessibility.reducesMotion),
            onComplete: onComplete
        )
    }

    private func makeLightGunSetup() -> LightGunSetupController {
        LightGunSetupController(
            detector: ConnectedGunDetectorImpl(),
            inputMonitoring: InputMonitoringPermissionImpl(),
            driver: GunDaemonClient(bundle: host.bundle),
            watchdog: watchdog,
            settings: SystemSettingsOpenerImpl(links: host.desktop.links)
        )
    }

    func makePreferences(
        config: AppConfig,
        accounts: MetadataAccounts?,
        onApply: @escaping @MainActor (AppConfig) -> Void,
        onSyncMedia: @escaping @MainActor () -> Void
    ) -> PreferencesWindowController {
        let preferences = PreferencesWindowController(
            config: config,
            controlChoices: controlChoices,
            consoleNaming: host.consoleNaming,
            coinPricing: host.coinPricing,
            arcadeCoins: ArcadeCoinStoreImpl(paths: config.paths, fs: host.files),
            metadataSources: MetadataAgentCatalog.standard(http: host.network, sources: .unavailable).descriptors,
            metadataAccounts: accounts ?? standaloneAccounts(config: config),
            gunCalibration: GunCalibrationClient(
                poster: calibrationHelper,
                launcher: GunCalibrationHelperLauncherImpl(files: host.files, helpers: host.helpers),
                closings: GunCalibrationClosedObserverImpl(center: host.desktop.helperSignals),
                app: host.desktop.app
            ),
            application: application,
            fs: host.files,
            links: host.desktop.links,
            app: host.desktop.app,
            updates: updates,
            onApply: onApply,
            onSyncMedia: onSyncMedia
        )
        preferences.emulatorInstallers = emulatorInstallers
        features.follow(.cabinetMode, as: preferences) { [weak preferences] in preferences?.offersCabinetMode = $0 }
        features.follow(.lightGuns, as: preferences) { [weak preferences] in preferences?.offersLightGuns = $0 }
        features.follow(.sinden, as: preferences) { [weak preferences] in preferences?.offersSinden = $0 }
        return preferences
    }

    /// Sign-in for Preferences opened before the library services exist.
    private func standaloneAccounts(config: AppConfig) -> MetadataAccounts {
        let sources = host.metadataSources(cacheDirectory: config.paths.cacheDirectory)
        return MetadataAccountsImpl(
            agents: MetadataAgentCatalog.standard(http: host.network, sources: sources).accountAgents,
            store: sources.credentials
        )
    }

    func connect(_ preferences: PreferencesWindowController, to services: LaunchServices) {
        preferences.padLayouts = services.padLayouts
        preferences.platformScanner = PlatformScannerImpl(library: services.library)
        preferences.platformCores = PlatformCoreInstallerImpl(
            cores: services.librarySources.libretroCores, folder: LibretroPlayerFolders(paths: services.paths).cores
        )
        preferences.platformBIOS = services.platformBIOS
    }
}
