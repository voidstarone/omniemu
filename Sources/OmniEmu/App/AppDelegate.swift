import AppKit
import GunCalibrationLib

/// Thin adapter between AppKit and the app: loads the config, runs the
/// first-run setup assistant, has `AppAssembling` build the services and windows, and
/// forwards menu, Preferences and termination events to the
/// coordinators that own them.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, TVMenuActions {
    private let assembler: AppAssembling
    private let menu = AppMainMenu()
    private lazy var sinden = assembler.makeSinden(status: menu)
    private lazy var recoil = assembler.makeRecoil(
        status: menu, onSessionChanged: { [weak self] armed in self?.gunSerialSessionChanged(armed: armed) }
    )

    private var config: AppConfig?
    /// Nil until setup is complete and the app has launched.
    private var services: LaunchServices?
    private var setupAssistant: SetupAssistantWindowController?
    private var preferencesController: PreferencesWindowController?
    private var replacesPreferencesOnClose = false

    /// How long a game may take to quit along with OmniEmu.
    private static let gameQuitTime: Duration = .seconds(15)

    private lazy var localGames: LocalGameStoring & LocalGameDisposing = {
        let store = assembler.makeLocalGames()
        store.onRecovered = { [weak self] folder in self?.reportRecoveredFiles(in: folder) }
        return store
    }()

    init(assembler: AppAssembling) {
        self.assembler = assembler
        super.init()
    }

    private func reportRecoveredFiles(in folder: URL) {
        NSLog("OmniEmu: files a game wrote are in %@", folder.path)
        guard let window = services?.mainWindowController.window, window.isVisible else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Files a game saved could not go back to its drive")
        alert.informativeText = String(localized: "They are kept in \(folder.path).")
        alert.beginSheetModal(for: window)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.install(actions: AppMainMenu.Actions(
            target: self,
            showAbout: #selector(showAbout(_:)),
            checkForUpdates: #selector(checkForUpdates(_:)),
            showPreferences: #selector(showPreferences(_:)),
            toggleSindenMode: #selector(toggleSindenBorder(_:)),
            rescanLibrary: #selector(rescanLibrary(_:)),
            fetchMetadata: #selector(fetchMetadata(_:)),
            fetchAllMetadata: #selector(fetchAllMetadata(_:)),
            openDonationPage: #selector(openDonationPage(_:))
        ), tvMenu: TVMenu(macView: assembler.macView), in: assembler.menuHost)
        assembler.features.follow(.cabinetMode, as: menu) { [weak menu] in menu?.showCabinetMode(offered: $0) }
        assembler.features.follow(.lightGuns, as: menu) { [weak menu] in menu?.showLightGuns(offered: $0) }
        assembler.features.follow(.sinden, as: menu) { [weak menu] in menu?.showSinden(offered: $0) }
        Task { await start() }
    }

    private func start() async {
        guard await assembler.oldData.takeOver() else { return }

        let config = assembler.loadConfig()
        self.config = config
        // Before the first window, so none opens in the wrong one.
        assembler.appearance.use(config.appearanceMode)
        assembler.features.use(config.features)
        assembler.aimCorrectionSync.sync(config.gunCalibration)
        followEmulatorInstallers()

        if config.setupCompleted {
            finishLaunching()
        } else {
            showSetupAssistant()
        }
    }

    /// First run: the assistant has the user choose emulators and cores and
    /// set up light guns, and saves that to the config before the main
    /// window appears.
    private func showSetupAssistant() {
        guard let config else { return }
        let assistant = assembler.makeSetupAssistant(config: config) { [weak self] updated in
            guard let self else { return }
            self.config = updated
            self.finishLaunching()
        }
        setupAssistant = assistant
        assistant.showWindow(nil)
        assembler.app.activate()
    }

    private func followEmulatorInstallers() {
        for installer in assembler.emulatorInstallers.all {
            installer.onInstalled = { [weak self, unowned installer] in self?.emulatorInstalled(installer) }
        }
    }

    /// Runs games with the copy OmniEmu set up. During setup there is nothing
    /// to do: the assistant finds the copy like any other.
    private func emulatorInstalled(_ installer: EmulatorInstaller) {
        // An edit in progress would be lost when Preferences shows the change.
        preferencesController?.finishTextEditing()
        guard var updated = config, updated.setupCompleted, let installed = assembler.config(for: installer) else { return }
        updated.use(installed)
        change(to: updated)
    }

    /// Takes over settings that something other than Preferences changed.
    private func change(to updated: AppConfig) {
        do {
            try assembler.save(updated)
        } catch {
            NSLog("OmniEmu: cannot save the changed settings: %@", error.localizedDescription)
        }
        apply(updated)
        preferencesController?.emulatorsChangedElsewhere(updated)
    }

    /// Once, where the user removed every game folder.
    private func mentionMissingGameFolders() {
        guard let config, services?.cabinetController.isActive == false else { return }
        assembler.gameFoldersNotice.show(for: config) { [weak self] in self?.showPreferences(nil) }
    }

    private func finishLaunching() {
        guard let config else { return }
        // Recoil feedback is live from app launch.
        recoil.start(with: config)
        // Sinden border: light gun games get the tracking border while the
        // mode is on.
        sinden.start(with: config)
        localGames.retention = config.localGames.retention
        localGames.takeOverLeftovers()
        let services = makeLaunchServices(config: config)
        // Stored before anything is shown: the volume prompt runs a modal
        // loop, and callbacks arriving during it resolve through `services`.
        self.services = services
        services.tvLibrary.setEnabled(assembler.tvSwitch.isOn)
        presentLibrary(services)
        assembler.updates?.start(respecting: self)
        assembler.coreUpdates.start(respecting: self)
    }

    private func makeLaunchServices(config: AppConfig) -> LaunchServices {
        assembler.makeLaunchServices(config: config, sinden: sinden, localGames: localGames, hooks: launchHooks())
    }

    private func launchHooks() -> LaunchServicesFactory.Hooks {
        LaunchServicesFactory.Hooks(
            currentConfig: { [weak self] in self?.config },
            changeConfig: { [weak self] updated in
                // An edit in progress would be lost when Preferences shows the change.
                self?.preferencesController?.finishTextEditing()
                self?.change(to: updated)
            },
            toggleCabinet: { [weak self] in self?.toggleCabinet() },
            toggleSindenMode: { [weak self] in self?.flipSindenMode() },
            showEmulator: { [weak self] key in self?.openPreferences { $0.show(config: $1, emulatorOf: key) } },
            aimCalibration: AimCalibrationFlow.Hooks(
                currentConfig: { [weak self] in self?.config },
                apply: { [weak self] config in self?.apply(config) },
                enterCabinet: { [weak self] in self?.toggleCabinet(skippingCalibration: true) },
                enterCabinetSkippingCalibration: { [weak self] in self?.toggleCabinet(skippingCalibration: true) }
            )
        )
    }

    /// Shows the library window, or cabinet mode when OmniEmu was quit from
    /// it, and reports disconnected game drives. Media directories are
    /// walked only when nothing was ever stored; otherwise Library > Rescan
    /// Library does it.
    private func presentLibrary(_ services: LaunchServices) {
        let opensCabinet = CabinetEntryPolicy.opensAtLaunch(
            isOffered: assembler.features.isOn(.cabinetMode), wasActive: assembler.cabinetMemory.wasActive
        )
        if opensCabinet {
            // Back to where the user left off: the calibration prompt is a
            // first-entry guard, not something to repeat on every launch.
            toggleCabinet(skippingCalibration: true)
        } else {
            services.mainWindowController.showWindow(nil)
        }
        assembler.app.activate()

        // Report game drives that are not connected yet, before the scan
        // refreshes the list. The registry was persisted by an earlier
        // session, so cached entries can already name the missing volumes.
        services.volumePrompt.refreshAndPrompt()
        followLibrary(services)
        mentionMissingGameFolders()
    }

    private func followLibrary(_ services: LaunchServices) {
        services.library.onNewGames = { [weak self] games in
            self?.newGamesFound(games)
        }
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

    /// New games are matched and get their artwork and details without
    /// being asked for. With downloads on for the whole library,
    /// `libraryDidChange` includes them.
    private func newGamesFound(_ games: [GameDefinition]) {
        guard let services, config?.downloadArtwork == false else { return }
        NSLog("OmniEmu: matching %d new games", games.count)
        services.metadata.fetchMissing(for: games)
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

    @objc func toggleTVLibrary(_ sender: Any?) {
        assembler.tvSwitch.isOn.toggle()
        services?.tvLibrary.setEnabled(assembler.tvSwitch.isOn)
    }

    /// Until the TV app is closed.
    @objc func toggleTVPads(_ sender: Any?) {
        guard let route = services?.padRoute else { return }
        route.move(to: route.place == .tv ? .mac : .tv)
    }

    @objc private func showAbout(_ sender: Any?) {
        guard let config else { return }
        assembler.aboutPanel.show(assembler.aboutCredits(for: config))
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        assembler.updates?.check()
        assembler.coreUpdates.check()
    }

    @objc private func openDonationPage(_ sender: Any?) {
        assembler.links.open(DonationPage.url)
    }

    // MARK: - Preferences

    @objc private func showPreferences(_ sender: Any?) {
        openPreferences { $0.show(config: $1) }
    }

    private func openPreferences(_ show: @escaping @MainActor (PreferencesWindowController, AppConfig) -> Void) {
        guard let config else { return }
        // Cabinet mode is the only window on screen while it is up: step
        // out of it for Preferences and come back when the window closes.
        if let cabinet = services?.cabinetController, cabinet.isActive {
            cabinet.suspend { [weak self] in self?.openPreferences(show) }
            return
        }
        let controller = preferencesController ?? makePreferencesController(config: config)
        preferencesController = controller
        show(controller, config)
    }

    private func makePreferencesController(config: AppConfig) -> PreferencesWindowController {
        let controller = assembler.makePreferences(
            config: config,
            accounts: services?.metadata.accounts,
            onApply: { [weak self] in self?.apply($0) },
            onSyncMedia: { [weak self] in self?.services?.library.scan() }
        )
        controller.onClose = { [weak self] in
            guard let self else { return }
            if self.replacesPreferencesOnClose {
                self.replacesPreferencesOnClose = false
                // Not while the window is still closing.
                Task { self.preferencesController = nil }
            }
            self.services?.cabinetController.resume()
        }
        controller.onCalibrateMAMEAim = { [weak self] in
            self?.showAimCalibration()
        }
        services.map { assembler.connect(controller, to: $0) }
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

    /// Takes over a changed configuration at once. Every setting reaches
    /// the running app here.
    func apply(_ newConfig: AppConfig) {
        let previousConfig = config
        config = newConfig
        assembler.appearance.use(newConfig.appearanceMode)
        assembler.features.use(newConfig.features)
        preferencesController?.currentConfig = newConfig
        services?.cabinetController.gunCalibration = newConfig.gunCalibration
        services?.cabinetController.setControlChoices(assembler.controlChoices.visible(hiding: newConfig.hiddenControlChoiceIDs))
        services?.libraryController.launchesGamesDirectly = newConfig.launchesGamesDirectly
        services?.libraryController.showsBoxesIn3D = newConfig.showsBoxesIn3D
        services?.libraryController.hiddenFilters = SidebarFilter.set(ids: newConfig.hiddenSidebarFilterIDs)
        services?.libraryController.tileCaptions = newConfig.gameTileCaptions
        services?.cabinetController.setTileCaptions(newConfig.gameTileCaptions)
        assembler.aimCorrectionSync.sync(newConfig.gunCalibration)
        assembler.syncGunCursor(with: newConfig)

        // Before launch there is nothing running to update: the services
        // are built from this config when setup completes.
        guard let services, let previousConfig else { return }
        localGames.retention = newConfig.localGames.retention
        recoil.configChanged(from: previousConfig, to: newConfig)
        sinden.configChanged(from: previousConfig, to: newConfig)
        if services.paths != newConfig.paths {
            // A running game still uses the old folders.
            services.launchService.whenIdle { [weak self] in self?.moveToCurrentDataFolders() }
        } else {
            services.apply(from: previousConfig, to: newConfig)
            if assembler.executables(of: previousConfig) != assembler.executables(of: newConfig) {
                // The Controls tab offers what the emulators can take.
                preferencesController?.padLayouts = services.padLayouts
            }
        }
    }

    /// Replaces the services with ones that read everything from the data
    /// folders now set. What the old folders hold stays there.
    private func moveToCurrentDataFolders(resumingCabinet: Bool = false) {
        guard let config, let old = services, old.paths != config.paths else { return }
        if old.cabinetController.isActive {
            old.cabinetController.suspend { [weak self] in self?.moveToCurrentDataFolders(resumingCabinet: true) }
            return
        }
        guard !old.mainWindowController.isFullScreen else {
            old.mainWindowController.leaveFullScreen { [weak self] in self?.moveToCurrentDataFolders(resumingCabinet: resumingCabinet) }
            return
        }
        NSLog("OmniEmu: moving to the data folders %@ and %@", config.paths.supportDirectory.path, config.paths.cacheDirectory.path)
        let oldWindow = old.mainWindowController.window
        let wasShown = oldWindow?.isVisible == true
        let wasSuspended = old.cabinetController.isSuspended
        old.retire()

        let new = makeLaunchServices(config: config)
        services = new
        new.tvLibrary.setEnabled(assembler.tvSwitch.isOn)
        if let oldWindow { new.mainWindowController.window?.setFrame(oldWindow.frame, display: false) }
        if wasShown {
            // Preferences stays in front.
            new.mainWindowController.window?.orderFront(nil)
            preferencesController?.window?.orderFront(nil)
        }
        if wasSuspended { new.cabinetController.startSuspended() }
        if resumingCabinet { new.cabinetController.resume() }
        followLibrary(new)
        if let preferencesController {
            assembler.connect(preferencesController, to: new)
            // Its sign-ins still belong to the old services.
            replacesPreferencesOnClose = true
        }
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
            isOffered: assembler.features.isOn(.cabinetMode),
            cabinetActive: cabinetController.isActive,
            needsAimCalibration: config.usesLightGuns && config.gunCalibration == nil,
            skippingCalibration: skippingCalibration
        )
        switch action {
        case .stay:
            break
        case .calibrateThenEnter:
            showAimCalibration(thenEnterCabinet: true)
        case .toggle:
            cabinetController.toggle()
        }
    }

    // MARK: - Library

    /// Library menu: walks every configured media directory again and
    /// stores the result.
    @objc private func rescanLibrary(_ sender: Any?) {
        services?.library.scan()
    }

    /// The game the Library menu acts on; nil means the whole library.
    private var menuSelection: GameDefinition? {
        guard let services, !services.cabinetController.isActive else { return nil }
        return services.libraryController.selectedGame
    }

    /// Library menu: asks every metadata source again about the selected
    /// game. With none selected, asks about the games still missing a match, an image or a player count, including the ones
    /// they had nothing for earlier. Works with automatic downloads switched off.
    @objc private func fetchMetadata(_ sender: Any?) {
        guard let services else { return }
        if let game = menuSelection {
            services.metadata.fetchAll(for: [game])
        } else {
            services.metadata.fetchIncomplete(for: services.library.entries)
        }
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
    /// Returns the new state, or nil before the config has loaded and
    /// while the feature is turned off.
    private func flipSindenMode() -> Bool? {
        guard let config, config.usesSinden else { return nil }
        let updated = sinden.toggle(config)
        self.config = updated
        preferencesController?.configChangedElsewhere(updated)
        return SindenModeToggle.isEnabled(updated.sindenBorder)
    }

    // MARK: - Termination

    /// Closing the last window quits, except when Preferences was the
    /// only window because cabinet mode stepped aside for it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard let cabinet = services?.cabinetController else { return true }
        return !cabinet.isActive && !cabinet.isSuspended
    }

    /// Copied games that are not kept are deleted before OmniEmu is gone, and
    /// only once the running one has quit and its saves are back on their drive.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        services?.launchService.cancelPreparation()
        guard !localGames.isEmpty else { return .terminateNow }
        services?.terminateRunningGames()
        Task {
            let deadline = ContinuousClock.now + Self.gameQuitTime
            while localGames.isInUse, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            await localGames.finish()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        services?.terminateRunningGames()
        services?.cursors.stop()
        recoil.stop()
        // Leave the guns' LEDs in self-control, not frozen on the player
        // display, once OmniEmu quits.
        services?.gunSerial.shutdown()
        sinden.shutdown()
        // The on-gun calibration helper must not outlive OmniEmu either.
        assembler.calibrationHelper.post(.quit)
        services?.tearDownControllers()
    }
}

extension AppDelegate: PlayActivity {
    var isPlaying: Bool {
        guard let services else { return false }
        return services.launchService.isBusy || services.cabinetController.isActive
    }

    func whenNoGameRuns(_ work: @escaping () -> Void) {
        guard let services else { return work() }
        services.launchService.whenIdle(work)
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// Rescanning waits for a running scan. Fetching does not: it goes by
    /// the games already listed.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(checkForUpdates(_:)):
            menuItem.title = AppMainMenu.updatesTitle(isUpdateWaiting: assembler.updates?.isUpdateWaiting == true)
            return assembler.updates?.canCheck == true
        case #selector(toggleTVLibrary(_:)):
            menuItem.state = assembler.tvSwitch.isOn ? .on : .off
            return true
        case #selector(toggleTVPads(_:)):
            menuItem.state = services?.padRoute.place == .tv ? .on : .off
            return services?.padRoute.isTVThere == true
        case #selector(rescanLibrary(_:)):
            return services?.library.isScanning == false
        case #selector(fetchMetadata(_:)):
            menuItem.title = AppMainMenu.fetchMetadataTitle(selected: menuSelection)
            return services?.library.entries.isEmpty == false
        case #selector(fetchAllMetadata(_:)):
            return services?.library.entries.isEmpty == false
        default:
            return true
        }
    }
}
