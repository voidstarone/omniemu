import AppKit
import GunCalibrationLib
import GunWatchdogLib

/// Thin adapter between AppKit and the app: loads the config, runs the
/// first-run wizard, builds `LaunchServices` through the composition root
/// and forwards menu, Preferences and termination events to the
/// coordinators that own them.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let menu = AppMainMenu()
    private let aimCorrectionSync: GunAimCorrectionSyncing = GunAimCorrectionSyncImpl()
    private let watchdog: GunWatchdogService = GunWatchdogServiceImpl()
    /// Reaches the on-gun calibration helper (spawned by Preferences) to
    /// make it quit with Mamer.
    private let calibrationHelper: GunCalibrationCommandPosting = GunCalibrationNotificationPoster()
    /// Docked controllers the cabinet's control selector and the Cabinet
    /// settings tab offer.
    private let controlChoices = ControlChoiceCatalog.standard
    private let cabinetMemory: CabinetModeMemory = CabinetModeMemoryImpl()
    private lazy var sinden: SindenModeCoordinator = SindenModeCoordinator(status: self.menu)
    private lazy var recoil: RecoilCoordinator = RecoilCoordinator(status: self.menu) { [weak self] armed in
        self?.gunSerialSessionChanged(armed: armed)
    }

    private var config: AppConfig?
    /// Nil until setup is complete and the app has launched.
    private var services: LaunchServices?
    private var setupWizard: SetupWizardWindowController?
    private var preferencesController: PreferencesWindowController?

    /// Saved settings the running app cannot honour until it is relaunched,
    /// measured against the launch config. Updated by every `apply`.
    private(set) var unappliedChanges: [UnappliedChange] = []
    /// Told after every `apply` with the current `unappliedChanges`, so a
    /// window can tell the user a relaunch is needed.
    var onUnappliedChangesChanged: (([UnappliedChange]) -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.install(actions: AppMainMenu.Actions(
            target: self,
            showPreferences: #selector(showPreferences(_:)),
            toggleSindenMode: #selector(toggleSindenBorder(_:)),
            rescanLibrary: #selector(rescanLibrary(_:)),
            fetchMetadata: #selector(fetchMetadata(_:)),
            fetchAllMetadata: #selector(fetchAllMetadata(_:))
        ))

        let config = AppConfig.load()
        self.config = config
        aimCorrectionSync.sync(config.gunCalibration)

        if config.setupCompleted {
            finishLaunching()
        } else {
            showSetupWizard()
        }
    }

    /// First run: the wizard explains the prerequisites (emulators, BIOS
    /// files and game folders must already be installed), detects what is on
    /// the machine, sets up light guns, and saves the user's choices back to the config before
    /// the main window appears.
    private func showSetupWizard() {
        guard let config else { return }
        let lightGuns = LightGunSetupController(
            detector: ConnectedGunDetectorImpl(),
            inputMonitoring: InputMonitoringPermissionImpl(),
            driver: GunDaemonClient(),
            watchdog: watchdog,
            settings: SystemSettingsOpenerImpl()
        )
        let wizard = SetupWizardWindowController(config: config, lightGuns: lightGuns, onComplete: { [weak self] updated in
            guard let self else { return }
            self.config = updated
            self.finishLaunching()
        })
        setupWizard = wizard
        wizard.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finishLaunching() {
        guard let config else { return }
        let services = makeLaunchServices(config: config)
        // Stored before anything is shown: the volume prompt runs a modal
        // loop, and callbacks arriving during it resolve through `services`.
        self.services = services
        presentLibrary(services)
    }

    private func makeLaunchServices(config: AppConfig) -> LaunchServices {
        LaunchServicesFactory(
            config: config,
            recoil: recoil,
            sinden: sinden,
            watchdog: watchdog,
            aimCorrectionSync: aimCorrectionSync,
            controlChoices: controlChoices,
            cabinetMemory: cabinetMemory,
            hooks: launchHooks()
        ).make()
    }

    private func launchHooks() -> LaunchServicesFactory.Hooks {
        LaunchServicesFactory.Hooks(
            currentConfig: { [weak self] in self?.config },
            toggleCabinet: { [weak self] in self?.toggleCabinet() },
            toggleSindenMode: { [weak self] in self?.flipSindenMode() },
            aimCalibration: AimCalibrationFlow.Hooks(
                currentConfig: { [weak self] in self?.config },
                apply: { [weak self] config in self?.apply(config) },
                enterCabinet: { [weak self] in self?.services?.cabinetController.toggle() },
                enterCabinetSkippingCalibration: { [weak self] in self?.toggleCabinet(skippingCalibration: true) }
            )
        )
    }

    /// Shows the library window, or cabinet mode when Mamer was quit from
    /// it, and reports disconnected game drives. Media directories are
    /// walked only when nothing was ever stored; otherwise Library > Rescan
    /// Library does it.
    private func presentLibrary(_ services: LaunchServices) {
        if cabinetMemory.wasActive {
            // Back to where the user left off: the calibration prompt is a
            // first-entry guard, not something to repeat on every launch.
            toggleCabinet(skippingCalibration: true)
        } else {
            services.mainWindowController.showWindow(nil)
        }
        NSApp.activate(ignoringOtherApps: true)

        // Report game drives that are not connected yet, before the scan
        // refreshes the list. The registry was persisted by an earlier
        // session, so cached entries can already name the missing volumes.
        services.volumePrompt.refreshAndPrompt()

        services.library.addObserver { [weak self] in
            self?.libraryDidChange()
        }
        services.metadata.accounts.addObserver { [weak self] in
            self?.metadataAccountsDidChange()
        }
        if services.library.needsLaunchScan {
            services.library.scan()
        }
    }

    /// Once a scan lands: kick thumbnail downloads and refresh the volume
    /// registry so counts and connected drives stay current for the next
    /// launch.
    private func libraryDidChange() {
        guard let services, let config, !services.library.isScanning else { return }
        if config.downloadArtwork, !services.library.entries.isEmpty {
            services.metadata.fetchMissing(for: services.library.entries)
        }
        services.volumePrompt.refreshAndPrompt()
    }

    /// A source was signed in to: ask it about the games it has not
    /// answered for yet.
    private func metadataAccountsDidChange() {
        guard let services, let config, config.downloadArtwork, !services.library.entries.isEmpty else { return }
        services.metadata.fetchMissing(for: services.library.entries, retryingFailures: true)
    }

    // MARK: - Preferences

    @objc private func showPreferences(_ sender: Any?) {
        guard let config else { return }
        // Cabinet mode is the only window on screen while it is up: step
        // out of it for Preferences and come back when the window closes.
        if let cabinet = services?.cabinetController, cabinet.isActive {
            cabinet.suspend { [weak self] in self?.showPreferences(nil) }
            return
        }
        if preferencesController == nil {
            preferencesController = makePreferencesController(config: config)
        }
        preferencesController?.show(config: config)
    }

    /// Sign-in for Preferences opened before the library services exist.
    private static func standaloneMetadataAccounts(config: AppConfig) -> MetadataAccounts {
        let sources = MetadataSourceServices.standard(cacheDirectory: config.paths.cacheDirectory)
        return MetadataAccountsImpl(
            agents: MetadataAgentCatalog.standard(sources: sources).accountAgents,
            store: sources.credentials
        )
    }

    private func makePreferencesController(config: AppConfig) -> PreferencesWindowController {
        let accounts = services?.metadata.accounts ?? Self.standaloneMetadataAccounts(config: config)
        let controller = PreferencesWindowController(config: config, controlChoices: controlChoices, metadataAccounts: accounts, onApply: { [weak self] newConfig in
            self?.apply(newConfig)
        }, onSyncMedia: { [weak self] in
            self?.services?.library.scan()
        })
        controller.onClose = { [weak self] in
            self?.services?.cabinetController.resume()
        }
        controller.onDetectDevices = { [weak self] completion in
            self?.detectInputDevices(completion: completion)
        }
        controller.onScanGuns = { [weak self] completion in
            guard let self, let config = self.config else {
                completion([])
                return
            }
            let players = GunPlayerStore(directory: config.paths.supportDirectory).load()
            completion(GunScanner.scan(players: players, dextActive: config.gunDaemonEnabled))
        }
        controller.onCalibrateMAMEAim = { [weak self] in
            self?.showAimCalibration()
        }
        controller.perGameMAMEOverrides = { [weak self] in
            self?.services?.gameMappings.snapshot() ?? [:]
        }
        controller.padLayouts = services?.padLayouts
        controller.onGunsCalibrated = { [weak self] in
            // The gun's own calibration leaves a small bias; measure it
            // with real shots and correct it per gun.
            self?.showAimCalibration()
        }
        controller.onWillCalibrateGuns = { [weak self] in
            // The gun samples its camera ~0.1 s after each calibration
            // shot; a recoil kick from the startup player display
            // (trigger pulls replay Z1/Z2) would skew the sample. End
            // that window now: fire-lights mode never recoils.
            self?.services?.gunSerial.enterFlashingMode()
        }
        return controller
    }

    /// Applies a configuration saved by the Preferences window. Recoil is
    /// restarted, the artwork lookup is rebuilt and Sinden status refreshed
    /// when their settings changed; the library is rescanned only when the
    /// change needs it (`LibraryRescanPolicy`). Settings that objects
    /// captured at launch are reported through `unappliedChanges`.
    func apply(_ newConfig: AppConfig) {
        let previousConfig = config
        config = newConfig
        services?.cabinetController.gunCalibration = newConfig.gunCalibration
        services?.cabinetController.setControlChoices(controlChoices.visible(hiding: newConfig.hiddenControlChoiceIDs))
        services?.libraryController.tileCaptions = newConfig.gameTileCaptions
        services?.cabinetController.setTileCaptions(newConfig.gameTileCaptions)
        aimCorrectionSync.sync(newConfig.gunCalibration)
        GunCursorFlagStore.sync(enabled: newConfig.gunDaemonEnabled && newConfig.gunCursorEnabled)

        // Before launch there is nothing running to update: the services
        // are built from this config when setup completes.
        guard let services, let previousConfig else { return }
        recoil.configChanged(from: previousConfig, to: newConfig)
        sinden.configChanged(from: previousConfig, to: newConfig)
        if AppConfigChanges.artworkLookupChanged(previousConfig, newConfig) {
            services.metadata.rebuildLookup(for: newConfig)
            NSLog("AppConfig.apply: artwork lookup rebuilt; existing grid previews keep the launch-time resolver until restart")
        }
        if LibraryRescanPolicy.shouldRescan(previous: previousConfig, next: newConfig) {
            services.library.scan()
        }
        reportUnappliedChanges(UnappliedChange.between(launched: services.launchConfig, current: newConfig))
    }

    private func reportUnappliedChanges(_ changes: [UnappliedChange]) {
        unappliedChanges = changes
        for change in changes {
            NSLog("AppConfig.apply: needs restart: %@", change.summary)
        }
        onUnappliedChangesChanged?(changes)
    }

    // MARK: - Guns and cabinet

    /// Fullscreen aim-calibration overlay on the cabinet screen. With
    /// `thenEnterCabinet`, cabinet mode opens when the calibration finishes
    /// (or is skipped with Esc) — the first-run path.
    private func showAimCalibration(thenEnterCabinet: Bool = false) {
        guard let config, let services else { return }
        services.aimCalibration.start(screenIndex: config.cabinetScreenIndex, thenEnterCabinet: thenEnterCabinet)
    }

    /// RecoilService reports session arming on the main thread; the idle
    /// LED display yields the ports for the session's duration.
    private func gunSerialSessionChanged(armed: Bool) {
        if armed {
            services?.gunSerial.suspend(for: "MAME session armed")
        } else {
            services?.gunSerial.resume(for: "MAME session armed")
        }
    }

    /// Cabinet toggle with a first-run guard: without saved aim
    /// calibration, the guns cannot cover the screen edges, so the entry
    /// runs the calibration overlay first. `skippingCalibration` is the
    /// overlay's own Esc path, which must not be sent back to the overlay.
    private func toggleCabinet(skippingCalibration: Bool = false) {
        guard let cabinetController = services?.cabinetController, let config else { return }
        let action = CabinetEntryPolicy.toggleAction(
            cabinetActive: cabinetController.isActive,
            hasAimCalibration: config.gunCalibration != nil,
            skippingCalibration: skippingCalibration
        )
        switch action {
        case .calibrateThenEnter:
            showAimCalibration(thenEnterCabinet: true)
        case .toggle:
            cabinetController.toggle()
        }
    }

    /// Probes MAME's input enumeration for the Preferences "Detect
    /// devices" button. Uses the first MAME light gun game as the probe
    /// vehicle (any working set boots far enough to print the input
    /// listing), runs on a background queue, and completes on whatever
    /// queue the caller provided — the window controller hops to the
    /// main actor before touching the UI.
    private func detectInputDevices(completion: @escaping @Sendable (Result<[MAMEInputListParser.Device], Error>) -> Void) {
        guard let mame = config?.emulators.first(where: { $0.id == "mame" }) else {
            completion(.failure(NSError(domain: "Mamer", code: 2, userInfo: [NSLocalizedDescriptionKey: "No MAME backend configured."])))
            return
        }
        guard let probeGame = MAMEProbeGame.choose(from: services?.library.entries ?? []) else {
            completion(.failure(NSError(domain: "Mamer", code: 3, userInfo: [NSLocalizedDescriptionKey: "No MAME games scanned yet — scan the library first, then detect."])))
            return
        }
        let executable = (mame.executable as NSString).expandingTildeInPath
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let output = try MAMEInputProbe.run(executable: executable, game: probeGame)
                completion(.success(MAMEInputListParser.parse(output)))
            } catch {
                completion(.failure(error))
            }
        }
    }

    // MARK: - Library

    /// Library menu: walks every configured media directory again and
    /// stores the result.
    @objc private func rescanLibrary(_ sender: Any?) {
        services?.library.scan()
    }

    /// Library menu: asks the metadata sources about the games still
    /// missing a match or an image, including the ones they had nothing
    /// for earlier. Works with automatic downloads switched off.
    @objc private func fetchMetadata(_ sender: Any?) {
        guard let services else { return }
        services.metadata.fetchIncomplete(for: services.library.entries)
    }

    /// Library menu with Shift held: asks again about every game,
    /// replacing downloaded artwork and details.
    @objc private func fetchAllMetadata(_ sender: Any?) {
        guard let services else { return }
        services.metadata.fetchAll(for: services.library.entries)
    }

    // MARK: - Sinden mode

    /// Game-menu toggle: flips Sinden mode. Persisted so the choice
    /// survives restarts.
    @objc private func toggleSindenBorder(_ sender: Any?) {
        _ = flipSindenMode()
    }

    /// The one Sinden mode switch behind the Game menu and cabinet toggles.
    /// Returns the new state, or nil before the config has loaded.
    private func flipSindenMode() -> Bool? {
        guard let config else { return nil }
        let updated = sinden.toggle(config)
        self.config = updated
        return SindenModeToggle.isEnabled(updated.sindenBorder)
    }

    // MARK: - Termination

    /// Closing the last window quits, except when Preferences was the
    /// only window because cabinet mode stepped aside for it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard let cabinet = services?.cabinetController else { return true }
        return !cabinet.isActive && !cabinet.isSuspended
    }

    func applicationWillTerminate(_ notification: Notification) {
        services?.terminateRunningGames()
        services?.cursors.stop()
        recoil.stop()
        // Leave the guns' LEDs in self-control, not frozen on the player
        // display, once Mamer quits.
        services?.gunSerial.shutdown()
        sinden.shutdown()
        // The on-gun calibration helper must not outlive Mamer either.
        calibrationHelper.post(.quit)
        services?.tearDownControllers()
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// Rescan Library and Fetch Metadata are unavailable before launch
    /// finishes and while a scan is running.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let libraryActions = [#selector(rescanLibrary(_:)), #selector(fetchMetadata(_:)), #selector(fetchAllMetadata(_:))]
        guard let action = menuItem.action, libraryActions.contains(action) else { return true }
        guard let library = services?.library else { return false }
        return !library.isScanning
    }
}
