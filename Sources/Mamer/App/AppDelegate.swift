import AppKit
import GunCalibrationLib
import GunWatchdogLib

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?
    private var cabinetController: CabinetWindowController?
    private var preferencesController: PreferencesWindowController?
    private var setupWizard: SetupWizardWindowController?
    private var calibrationController: GunCalibrationWindowController?

    private var library: GameLibrary!
    private var favorites: FavoriteStore!
    private var artworkResolver: ArtworkResolver!
    private var artworkLoader: ArtworkImageLoader!
    private var artworkFetcher: ArtworkFetcher!
    private var launchService: GameLaunchService!
    private var libraryController: LibraryViewController?
    private var cursors: MultiCursorController!
    private var gunDaemon: GunDaemonClient?
    private var config: AppConfig!
    private var recoil: RecoilService?
    private var recoilStatusItem: NSMenuItem?
    private var gunSerial: GunSerialController?
    private let aimCorrectionSync: GunAimCorrectionSyncing = GunAimCorrectionSyncImpl()
    private var sindenOverlay: SindenHelperClient?
    private var sindenStatusItem: NSMenuItem?
    private var volumeTracker: LibraryVolumeTracker?
    private var volumePromptShown = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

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
    /// the machine, and saves the user's choices back to the config before
    /// the main window appears.
    private func showSetupWizard() {
        let wizard = SetupWizardWindowController(config: config) { [weak self] updated in
            guard let self else { return }
            self.config = updated
            self.finishLaunching()
        }
        setupWizard = wizard
        wizard.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finishLaunching() {
        guard let config else { return }

        // Recoil feedback is live from app launch: the service connects to
        // MAME's output network server and arms the light guns whenever a
        // game session starts. A nil config means disabled.
        let recoilConfig = config.recoil ?? RecoilConfig(enabled: false)
        if recoilConfig.enabled {
            // Player assignment follows the product identity (0x5750 ->
            // player 1, 0x5751 -> player 2), the same rule the dext uses to
            // fix slots. The DIP-derived key-set store must not move the
            // slot — it only picks which keyboard keys the gun types — or a
            // stale entry cross-wires the guns' recoil and LEDs.
            let service = RecoilService(config: recoilConfig, paths: config.paths,
                                        playerForPID: { pid in GunModel.productPlayer(pid: pid) })
            service.onStatus = { [weak self] text in
                self?.recoilStatusItem?.title = text
            }
            // The idle LED display must yield the serial ports the moment a
            // game session arms its guns, and take them back afterwards.
            service.onSessionChanged = { [weak self] armed in
                self?.gunSerialSessionChanged(armed: armed)
            }
            service.start()
            recoil = service
        } else {
            recoilStatusItem?.title = "Recoil: disabled"
        }

        // Sinden border: a mode enabled in Settings. When on, light gun
        // games get the white tracking border overlay. A nil config means
        // the mode is off.
        let sindenConfig = config.sindenBorder ?? SindenBorderConfig(enabled: false)
        sindenOverlay = SindenHelperClient(thicknessFraction: sindenConfig.borderThickness)
        updateSindenStatus()

        favorites = FavoriteStore(paths: config.paths)
        let infoOverrides = GameInfoOverridesStore(paths: config.paths)
        // Shared between the MAME provider (launch-time ctrlr generation)
        // and the Get Info panel (editor), so per-game edits reach the
        // next launch without reloading anything.
        let gameMappings = MAMEGameMappingStore(paths: config.paths)
        let availableEmulators = config.availableEmulators()
        let providers = availableEmulators.compactMap {
            EmulatorProviderFactory.make(
                config: $0,
                dependencies: EmulatorProviderFactory.Dependencies(
                    recoilOutput: recoilConfig.enabled,
                    paths: config.paths,
                    // catver.ini is metadata (arcade genres), not artwork;
                    // fetch it even when artwork downloads are off.
                    allowCategoryDownload: true,
                    mameMappings: config.mameMappings,
                    gunCalibration: config.gunCalibration,
                    gameMappings: gameMappings,
                    reaperBindings: config.reaperBindings
                )
            )
        }
        // Every console a configured emulator can produce, so the sidebar
        // lists set-up consoles even before any games scan for them.
        let configuredConsoles = config.emulators.flatMap { emulator in
            ConsoleCatalog.configuredConsoles(
                emulatorID: emulator.id,
                softwareListMachines: emulator.mediaDirectories.compactMap(\.group),
                hasArcadeDirectories: emulator.mediaDirectories.contains { $0.group == nil }
            )
        }
        library = GameLibrary(providers: providers, favorites: favorites, infoOverrides: infoOverrides, paths: config.paths, configuredConsoles: configuredConsoles)

        let artDirs = Dictionary(config.emulators.map { ($0.id, $0.artworkDirectories) }, uniquingKeysWith: { first, _ in first })
        artworkResolver = ArtworkResolver(artworkDirectories: artDirs, paths: config.paths)
        artworkLoader = ArtworkImageLoader(resolver: artworkResolver)
        artworkFetcher = ArtworkFetcher(thumbnailSystems: config.thumbnailSystems, resolver: artworkResolver, paths: config.paths)

        launchService = GameLaunchService(library: library)
        launchService.onWillLaunch = { [weak self] game, context in
            guard let self else { return }
            // The driver forgets aim corrections when its process
            // restarts; resend so stick/pad aim matches the barrel.
            self.aimCorrectionSync.sync(self.config.gunCalibration)
            // Light gun games own the gun serial ports (recoil/LEDs); yield
            // the idle player display before the emulator takes over.
            if game.isLightGun {
                self.gunSerial?.suspend(for: "game launch")
            }
            switch context {
            case .desktop:
                break
            case .cabinet:
                // Release the seized pad so the emulator's SDL can open it as
                // player 1 instead of fighting Mamer over exclusive access.
                self.cabinetController?.suspendGamepadForGame()
            }
        }
        launchService.onDidLaunch = { [weak self] game, _, pid in
            guard let self else { return }
            // Sinden mode: light gun games get the tracking border. The
            // helper overlays fullscreen games and fits windowed ones.
            if game.isLightGun, self.sindenModeEnabled {
                self.sindenOverlay?.show(pid: pid)
            }
        }
        launchService.onGameEnded = { [weak self] game, context in
            guard let self else { return }
            self.sindenOverlay?.hide()
            if game.isLightGun {
                self.gunSerial?.resume()
            }
            // Also runs when the emulator fails to start, so the front end is
            // restored instead of staying hidden.
            NSApp.activate(ignoringOtherApps: true)
            switch context {
            case .desktop:
                self.mainWindowController?.window?.makeKeyAndOrderFront(nil)
            case .cabinet:
                // Game over: take the pad back for cabinet navigation.
                self.cabinetController?.restoreAfterGame()
            }
        }

        cursors = MultiCursorController(
            playerStore: GunPlayerStore(directory: config.paths.supportDirectory),
            pinSystemCursor: config.pinSystemCursor,
            ignoreRealGunPIDs: config.gunDaemonEnabled
        )
        // Mirror the explicit cursor-control opt-in into the flag file the
        // gun watchdog daemon watches. The daemon allows the gunwarp cursor
        // tool only while this is on AND a gun is plugged in.
        GunCursorFlagStore.sync(enabled: config.gunDaemonEnabled && config.gunCursorEnabled)
        if config.gunDaemonEnabled {
            // Virtual-HID pipeline: the MamerGunHID extension claims the
            // real guns and publishes virtual devices in their place.
            let daemon = GunDaemonClient()
            daemon.start()
            gunDaemon = daemon
            // The watchdog daemon kills the scratch gunwarp cursor tool the
            // moment the opt-in is off or the last gun is unplugged.
            GunWatchdogService.registerIfNeeded()
        }
        cursors.start()

        // Idle gun LED display: the side LEDs show the gun's player number,
        // and every trigger pull replays the fire command (animation + back
        // to the player count). Games and calibration suspend it so their
        // own feedback owns the serial ports. Player assignment is product
        // identity (0x5750 -> P1), the same rule as the dext slot map.
        let gunSerial = GunSerialController(
            playerForPID: { pid in GunModel.productPlayer(pid: pid) }
        )
        self.gunSerial = gunSerial
        cursors.onGunAttached = { gunSerial.gunAttached($0) }
        cursors.onGunDetached = { gunSerial.gunDetached($0) }
        cursors.onGunTriggerPressed = { gunSerial.triggerPulled($0) }

        let libraryVC = LibraryViewController(
            library: library,
            favorites: favorites,
            artworkLoader: artworkLoader,
            gameMappings: gameMappings,
            systemMappings: config.mameMappings ?? MAMEMappingConfig()
        )
        libraryController = libraryVC
        libraryVC.onLaunch = { [weak self] game, lightGuns in
            self?.launchService.launch(game, lightGuns: lightGuns, context: .desktop)
        }
        libraryVC.onCabinetToggle = { [weak self] in self?.toggleCabinet() }

        let main = MainWindowController(libraryVC: libraryVC)
        main.onCabinetToggle = { [weak self] in self?.toggleCabinet() }
        mainWindowController = main

        cabinetController = CabinetWindowController(
            library: library,
            favorites: favorites,
            artworkLoader: artworkLoader,
            launchService: launchService,
            cursors: cursors,
            screenIndex: config.cabinetScreenIndex,
            mameDirectory: mameDirectory,
            manualSindenBorderToggle: { [weak self] in self?.toggleManualSindenBorder() },
            gunDaemonEnabled: config.gunDaemonEnabled,
            gunCalibration: config.gunCalibration
        )
        cabinetController?.onExit = { [weak self] in
            self?.mainWindowController?.window?.makeKeyAndOrderFront(nil)
        }

        main.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Report game drives that are not connected yet, before the scan
        // refreshes the list. The registry was persisted by an earlier
        // session, so cached entries can already name the missing volumes.
        volumeTracker = LibraryVolumeTracker(paths: config.paths)
        updateVolumeRegistryAndPrompt()

        // Kick thumbnail downloads once the first scan lands.
        library.addObserver { [weak self] in
            guard let self, !self.library.isScanning else { return }
            if self.config.downloadArtwork, !self.library.entries.isEmpty {
                let fetcher = self.artworkFetcher
                let games = self.library.entries
                Task { await fetcher?.fetchMissing(for: games) }
            }
            // The scan just finished: refresh the volume registry so counts
            // and connected drives stay current for the next launch.
            self.updateVolumeRegistryAndPrompt()
        }

        library.scan()
    }

    // MARK: - Volume tracking

    /// Refreshes the persisted volume registry from the current library and
    /// prompts once per launch when a referenced volume is disconnected.
    private func updateVolumeRegistryAndPrompt() {
        guard let volumeTracker, let config else { return }
        let roots = LibraryVolumeTracker.referencedVolumeRoots(
            mediaDirectories: config.emulators.flatMap(\.mediaDirectories),
            artworkDirectories: config.emulators.flatMap(\.artworkDirectories)
        )
        volumeTracker.refresh(from: library.entries, referencedRoots: roots)
        guard !volumePromptShown else { return }
        let mounted = Self.mountedVolumeURLs()
        var missing = volumeTracker.missingVolumes(mountedRootPaths: mounted.roots, mountedUUIDs: mounted.uuids)
        // A referenced volume the registry has never seen mounted (first run
        // with the drive unplugged) still gets a prompt entry, named from
        // its mount path and counted from the cached entries.
        let recordedRoots = Set(missing.map(\.rootPath))
        missing += LibraryVolumeTracker.missingPlaceholders(
            referencedRoots: roots,
            entries: library.entries,
            mountedRootPaths: mounted.roots,
            recordedRoots: recordedRoots
        )
        missing.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard !missing.isEmpty else { return }
        volumePromptShown = true
        presentMissingVolumesAlert(missing)
    }

    private static func mountedVolumeURLs() -> (roots: Set<String>, uuids: Set<String>) {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeUUIDStringKey],
            options: [.skipHiddenVolumes]
        ) ?? []
        var roots = Set<String>()
        var uuids = Set<String>()
        for url in urls {
            roots.insert(url.path)
            if let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]),
               let uuid = values.volumeUUIDString {
                uuids.insert(uuid)
            }
        }
        return (roots, uuids)
    }

    private func presentMissingVolumesAlert(_ volumes: [LibraryVolume]) {
        // Recheck at show time: a volume can mount while the app starts, and
        // a share remounted under a new name stays reachable to the scanner.
        // Skip the prompt entirely and load the games instead.
        let mediaPaths = config.emulators.flatMap(\.mediaDirectories)
            .map { ($0.path as NSString).expandingTildeInPath }
        let stillMissing = LibraryVolumeTracker.stillMissing(
            volumes,
            mountedRootPaths: Self.mountedVolumeURLs().roots,
            mediaDirectoryPaths: mediaPaths
        )
        guard !stillMissing.isEmpty else {
            NSLog("Mamer: volume prompt skipped; volume mounted during startup, rescanning")
            library.scan()
            return
        }
        NSLog("Mamer: prompting to mount disconnected volumes: %@", stillMissing.map(\.name).joined(separator: ", "))
        let lines = stillMissing.map { volume in
            var parts = [String]()
            if volume.gameCount > 0 { parts.append("\(volume.gameCount) games") }
            if volume.biosCount > 0 { parts.append("\(volume.biosCount) BIOS files") }
            let suffix = parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
            return "• \(volume.name)\(suffix)"
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = stillMissing.count == 1 ? "Connect the game volume" : "Connect the game volumes"
        alert.informativeText = "Games on the following volumes are unavailable:\n\n\(lines.joined(separator: "\n"))\n\nPlug in the drive or mount the share, then click Rescan to load its games. If the volume is connected under a different name, update your game folders in Preferences."
        alert.addButton(withTitle: "Rescan")
        alert.addButton(withTitle: "Continue Without It")
        if alert.runModal() == .alertFirstButtonReturn {
            library.scan()
        }
    }

    // MARK: - Preferences

    @objc private func showPreferences(_ sender: Any?) {
        guard let config else { return }
        if preferencesController == nil {
            preferencesController = PreferencesWindowController(config: config, onApply: { [weak self] newConfig in
                self?.apply(newConfig)
            }, onSyncMedia: { [weak self] in
                self?.library.scan()
            })
            preferencesController?.onDetectDevices = { [weak self] completion in
                self?.detectInputDevices(completion: completion)
            }
            preferencesController?.onScanGuns = { [weak self] completion in
                guard let self else {
                    completion([])
                    return
                }
                let players = GunPlayerStore(directory: self.config.paths.supportDirectory).load()
                completion(GunScanner.scan(players: players, dextActive: self.config.gunDaemonEnabled))
            }
            preferencesController?.onCalibrateMAMEAim = { [weak self] in
                self?.showAimCalibration()
            }
            preferencesController?.onGunsCalibrated = { [weak self] in
                // The gun's own calibration leaves a small bias; measure it
                // with real shots and correct it per gun.
                self?.showAimCalibration()
            }
            preferencesController?.onWillCalibrateGuns = { [weak self] in
                // The gun samples its camera ~0.1 s after each calibration
                // shot; a recoil kick from the startup player display
                // (trigger pulls replay Z1/Z2) would skew the sample. End
                // that window now: fire-lights mode never recoils.
                self?.gunSerial?.enterFlashingMode()
            }
        }
        preferencesController?.show(config: config)
    }

    /// Fullscreen aim-calibration overlay on the cabinet screen. Samples
    /// the guns at the four screen edges and persists the bounds MAME maps
    /// to the screen. With `thenEnterCabinet`, cabinet mode opens when the
    /// calibration finishes (or is skipped with Esc) — the first-run path.
    private func showAimCalibration(thenEnterCabinet: Bool = false) {
        guard let config else { return }
        let controller = GunCalibrationWindowController(
            cursors: cursors,
            screenIndex: config.cabinetScreenIndex
        ) { [weak self] calibration in
            guard let self, var newConfig = self.config else { return }
            self.gunSerial?.resume()
            newConfig.gunCalibration = calibration
            do {
                try newConfig.save()
            } catch {
                NSLog("Mamer: failed to save gun aim calibration: %@", error.localizedDescription)
            }
            self.apply(newConfig)
            NSLog("Mamer: gun aim calibration saved (%@)",
                  calibration.map { "slot \($0.key): x \($0.value.xMin)...\($0.value.xMax), y \($0.value.yMin)...\($0.value.yMax)" }
                      .sorted()
                      .joined(separator: "; "))
            if thenEnterCabinet {
                self.cabinetController?.toggle()
            }
        }
        controller.onCancel = { [weak self] in
            self?.gunSerial?.resume()
            if thenEnterCabinet {
                self?.toggleCabinet()
            }
        }
        calibrationController = controller
        // Trigger pulls during aim sampling must not fire the gun: the
        // recoil would disturb the shot being measured.
        gunSerial?.suspend(for: "aim calibration")
        controller.start()
    }

    /// RecoilService reports session arming on the main thread; the idle
    /// LED display yields the ports for the session's duration.
    private func gunSerialSessionChanged(armed: Bool) {
        if armed {
            gunSerial?.suspend(for: "MAME session armed")
        } else {
            gunSerial?.resume()
        }
    }

    /// Cabinet toggle with a first-run guard: without saved aim
    /// calibration, the guns cannot cover the screen edges, so the entry
    /// runs the calibration overlay first.
    private func toggleCabinet() {
        guard let cabinetController else { return }
        if cabinetController.isActive {
            cabinetController.toggle()
        } else if config.gunCalibration == nil {
            showAimCalibration(thenEnterCabinet: true)
        } else {
            cabinetController.toggle()
        }
    }

    /// Probes MAME's input enumeration for the Preferences "Detect
    /// devices" button. Uses the first MAME light gun game as the probe
    /// vehicle (any working set boots far enough to print the input
    /// listing), runs on a background queue, and completes on whatever
    /// queue the caller provided — the window controller hops to the
    /// main actor before touching the UI.
    private func detectInputDevices(completion: @escaping (Result<[MAMEInputListParser.Device], Error>) -> Void) {
        guard let mame = config?.emulators.first(where: { $0.id == "mame" }) else {
            completion(.failure(NSError(domain: "Mamer", code: 2, userInfo: [NSLocalizedDescriptionKey: "No MAME backend configured."])))
            return
        }
        let games = library?.entries ?? []
        let probeGame = (games.first { $0.emulatorID == "mame" && $0.isLightGun }
            ?? games.first { $0.emulatorID == "mame" })?.shortName
        guard let probeGame else {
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

    /// Applies a configuration saved by the Preferences window. Recoil is
    /// restarted, artwork paths are rebuilt, Sinden status is refreshed, and
    /// the library is rescanned. Emulator provider instances and controllers
    /// that captured launch-time values are rebuilt only at launch, so those
    /// changes are deferred (and logged) until the next start.
    func apply(_ newConfig: AppConfig) {
        let previousConfig = config
        config = newConfig
        cabinetController?.gunCalibration = newConfig.gunCalibration
        aimCorrectionSync.sync(newConfig.gunCalibration)
        GunCursorFlagStore.sync(enabled: newConfig.gunDaemonEnabled && newConfig.gunCursorEnabled)

        let previousRecoil = previousConfig?.recoil ?? RecoilConfig(enabled: false)
        let nextRecoil = newConfig.recoil ?? RecoilConfig(enabled: false)
        let pathsChanged = previousConfig?.paths != newConfig.paths
        if pathsChanged || !Self.recoilConfigsMatch(previousRecoil, nextRecoil) {
            recoil?.onStatus = nil
            recoil?.stop()
            recoil = nil
            if nextRecoil.enabled {
                let service = RecoilService(config: nextRecoil, paths: newConfig.paths,
                                            playerForPID: { pid in GunModel.productPlayer(pid: pid) })
                service.onStatus = { [weak self] text in
                    self?.recoilStatusItem?.title = text
                }
                service.start()
                recoil = service
            } else {
                recoilStatusItem?.title = "Recoil: disabled"
            }
        }

        let previousSinden = previousConfig?.sindenBorder ?? SindenBorderConfig(enabled: false)
        let nextSinden = newConfig.sindenBorder ?? SindenBorderConfig(enabled: false)
        if previousSinden.borderThickness != nextSinden.borderThickness || sindenOverlay == nil {
            sindenOverlay?.updateThickness(nextSinden.borderThickness)
        }
        updateSindenStatus()

        let artworkDirectories = Dictionary(
            newConfig.emulators.map { ($0.id, $0.artworkDirectories) },
            uniquingKeysWith: { first, _ in first }
        )
        let previousArtworkDirectories = previousConfig.map { config in
            Dictionary(config.emulators.map { ($0.id, $0.artworkDirectories) }, uniquingKeysWith: { first, _ in first })
        }
        if previousConfig == nil || pathsChanged
            || previousArtworkDirectories != artworkDirectories
            || previousConfig?.thumbnailSystems != newConfig.thumbnailSystems {
            artworkResolver = ArtworkResolver(artworkDirectories: artworkDirectories, paths: newConfig.paths)
            artworkFetcher = ArtworkFetcher(
                thumbnailSystems: newConfig.thumbnailSystems,
                resolver: artworkResolver,
                paths: newConfig.paths
            )
            // Existing grid controllers hold the loader built at launch with
            // its old resolver; only later loads/downloads see the new paths.
            NSLog("AppConfig.apply: artwork lookup rebuilt; existing grid previews keep the launch-time resolver until restart")
        }

        // The provider list (and therefore executable/media-directory launch
        // behavior) is immutable after launch. Rescanning refreshes the game
        // list with the current providers; provider changes need a relaunch.
        library.scan()

        let emulatorsChanged = !Self.emulatorConfigsMatch(previousConfig?.emulators ?? [], newConfig.emulators)
        if emulatorsChanged || previousConfig?.cabinetScreenIndex != newConfig.cabinetScreenIndex {
            NSLog("AppConfig.apply: emulator provider and cabinet window wiring are fixed at launch; game-source and cabinet screen/bezel changes apply after restart. Library rescan uses the existing providers.")
        }
        if pathsChanged {
            NSLog("AppConfig.apply: recoil and artwork use the new paths immediately; favorites and the library cache keep their launch-time locations.")
        }
    }

    private static func recoilConfigsMatch(_ lhs: RecoilConfig, _ rhs: RecoilConfig) -> Bool {
        lhs.enabled == rhs.enabled
            && lhs.host == rhs.host
            && lhs.port == rhs.port
            && lhs.gunSlots == rhs.gunSlots
            && lhs.screenMode == rhs.screenMode
    }

    private static func emulatorConfigsMatch(_ lhs: [EmulatorConfig], _ rhs: [EmulatorConfig]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { left, right in
            left.id == right.id
                && left.displayName == right.displayName
                && left.executable == right.executable
                && left.mediaDirectories == right.mediaDirectories
                && left.artworkDirectories == right.artworkDirectories
                && left.extraArgs == right.extraArgs
                && left.lightgunExtraArgs == right.lightgunExtraArgs
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Never leave an emulator running after Mamer quits. Querying the
        // launchers covers both the library window path and cabinet mode.
        for launcher in library?.activeLaunchers ?? [] {
            launcher.terminate()
        }
        cursors?.stop()
        recoil?.stop()
        // Leave the guns' LEDs in self-control, not frozen on the player
        // display, once Mamer quits.
        gunSerial?.shutdown()
        // Stop the Sinden border helper so the overlay never outlives Mamer.
        sindenOverlay?.shutdown()
        // Explicit teardown: controllers must not remove observers from
        // deinit because that would require hopping back to the main actor.
        libraryController?.tearDown()
        cabinetController?.tearDown()
    }

    /// MAME executable directory, when a MAME provider is configured. Used
    /// for MAME-side assets like the cabinet bezel image.
    private var mameDirectory: URL? {
        config.availableEmulators()
            .first { $0.id == "mame" }
            .map { URL(fileURLWithPath: $0.executable).deletingLastPathComponent() }
    }

    /// Sinden mode is a settings toggle: on means light gun games get the
    /// tracking border overlay.
    private var sindenModeEnabled: Bool {
        (config?.sindenBorder ?? SindenBorderConfig(enabled: false)).enabled
    }

    /// Reflects Sinden mode state in the Game menu.
    private func updateSindenStatus() {
        guard let item = sindenStatusItem else { return }
        if sindenModeEnabled {
            item.title = "Sinden border: on"
            item.state = .on
        } else {
            item.title = "Sinden border: off"
            item.state = .off
        }
    }

    /// Game-menu toggle: flips Sinden mode. Persisted so the choice
    /// survives restarts.
    @objc private func toggleSindenBorder(_ sender: Any?) {
        guard config != nil else { return }
        var sinden = config.sindenBorder ?? SindenBorderConfig()
        sinden.enabled.toggle()
        config.sindenBorder = sinden
        do {
            try config.save()
        } catch {
            NSLog("Mamer: failed to save Sinden mode toggle: %@", error.localizedDescription)
        }
        refreshSindenOverlay()
        updateSindenStatus()
    }

    /// Cabinet-mode Sinden mode toggle, same master switch as the Game menu.
    /// Returns the new state. Persisted immediately.
    private func toggleManualSindenBorder() -> Bool? {
        var sinden = config.sindenBorder ?? SindenBorderConfig()
        sinden.enabled.toggle()
        config.sindenBorder = sinden
        do {
            try config.save()
        } catch {
            NSLog("Mamer: failed to save Sinden mode toggle: %@", error.localizedDescription)
        }
        refreshSindenOverlay()
        updateSindenStatus()
        return sinden.enabled
    }

    /// Shows or hides the overlay to match the mode, so the cabinet-mode
    /// toggle gives immediate visual feedback.
    private func refreshSindenOverlay() {
        if sindenModeEnabled {
            sindenOverlay?.show()
        } else {
            sindenOverlay?.hide()
        }
    }

    // MARK: - Menu

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Mamer", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let preferencesItem = NSMenuItem(title: "Preferences", action: #selector(showPreferences(_:)), keyEquivalent: ",")
        preferencesItem.target = self
        appMenu.addItem(preferencesItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Mamer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let gameMenuItem = NSMenuItem()
        mainMenu.addItem(gameMenuItem)
        let gameMenu = NSMenu(title: "Game")
        gameMenu.addItem(withTitle: "Launch Game", action: #selector(LibraryViewController.launchSelectedGame(_:)), keyEquivalent: "\r")
        gameMenu.addItem(withTitle: "Toggle Favorite", action: #selector(LibraryViewController.toggleFavorite(_:)), keyEquivalent: "f")
        gameMenu.addItem(withTitle: "Get Info", action: #selector(LibraryViewController.showGameInfo(_:)), keyEquivalent: "i")
        gameMenu.addItem(.separator())
        let cabinetItem = NSMenuItem(title: "Enter Cabinet Mode", action: #selector(MainWindowController.toggleCabinet(_:)), keyEquivalent: "F")
        cabinetItem.keyEquivalentModifierMask = [.command, .shift]
        gameMenu.addItem(cabinetItem)
        gameMenu.addItem(.separator())
        let recoilItem = NSMenuItem(title: "Recoil: starting…", action: nil, keyEquivalent: "")
        recoilItem.isEnabled = false
        gameMenu.addItem(recoilItem)
        recoilStatusItem = recoilItem
        let sindenItem = NSMenuItem(title: "Sinden border: checking…", action: #selector(toggleSindenBorder(_:)), keyEquivalent: "")
        sindenItem.target = self
        gameMenu.addItem(sindenItem)
        sindenStatusItem = sindenItem
        gameMenuItem.submenu = gameMenu

        NSApp.mainMenu = mainMenu
    }
}
