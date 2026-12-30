import AppKit

/// Programmatic AppKit preferences window. Coordinates the tab views,
/// applies every edit as it is made, and stays out of per-tab UI: each
/// tab owns its controls and reports edits upward, so this controller only
/// changes when window policy changes.
@MainActor
final class PreferencesWindowController: NSWindowController, PlatformsTabViewDelegate, DirectoriesTabViewDelegate, FeaturesTabViewDelegate, AppearanceTabViewDelegate, CabinetTabViewDelegate, MetadataSourcesTabViewDelegate {
    private let onApply: @MainActor (AppConfig) -> Void
    private let onSyncMedia: @MainActor () -> Void
    private let fs: FileSystem

    /// The config in force, which edits start from.
    var currentConfig: AppConfig

    private let platformsTab: PlatformsTabView
    private let directoriesTab = DirectoriesTabView()
    private let featuresTab: FeaturesTabView
    private let appearanceTab: AppearanceTabView
    private let consoleNaming: ConsoleNaming
    private let cabinetTab: CabinetTabView
    private let cabinetItem = NSTabViewItem(identifier: "cabinet")
    private let metadataItem = NSTabViewItem(identifier: "metadataSources")
    /// The Cabinet tab is there only along with cabinet mode.
    var offersCabinetMode = false {
        didSet {
            guard offersCabinetMode != oldValue else { return }
            updatesTab?.offersCabinetMode = offersCabinetMode
            if offersCabinetMode {
                tabView.insertTabViewItem(cabinetItem, at: tabView.indexOfTabViewItem(metadataItem) + 1)
            } else {
                tabView.removeTabViewItem(cabinetItem)
            }
        }
    }
    /// The gun settings are there only along with light guns.
    var offersLightGuns: Bool {
        get { featuresTab.offersLightGuns }
        set { featuresTab.offersLightGuns = newValue }
    }
    /// Shown only along with light guns.
    var offersSinden: Bool {
        get { featuresTab.offersSinden }
        set { featuresTab.offersSinden = newValue }
    }
    private let metadataSourcesTab: MetadataSourcesTabView
    /// Nil for a build that does not update itself.
    private let updatesTab: UpdatesTabView?

    /// Spawns the calibration helper on demand; the helper exits with
    /// OmniEmu via the notification on terminate.
    private let gunCalibration: GunCalibrationClient
    private let app: AppActivating
    private let links: LinkOpening

    /// Fills the Controls tab; wired by the app delegate once the library
    /// services exist.
    var padLayouts: PadLayoutPresenter? {
        didSet { showControlsPane() }
    }
    /// Scans one platform from the Platforms tab; wired like `padLayouts`.
    var platformScanner: PlatformScanning? {
        didSet { platformsTab.scanner = platformScanner }
    }
    /// Downloads the built-in player's cores; wired like `padLayouts`.
    var platformCores: PlatformCoreInstalling? {
        didSet { platformsTab.cores = platformCores }
    }
    /// Takes in the BIOS files they need; wired like `padLayouts`.
    var platformBIOS: PlatformBIOSInstalling? {
        didSet { platformsTab.bios = platformBIOS }
    }
    /// Sets up emulators OmniEmu can have a copy of its own of.
    var emulatorInstallers: EmulatorInstallerCatalog? {
        didSet { platformsTab.installers = emulatorInstallers }
    }
    private var controlsPane: ControlsPaneController?
    private let controlsItem = NSTabViewItem(identifier: "controls")
    /// Opens OmniEmu's aim-calibration overlay; wired by the app delegate.
    var onCalibrateMAMEAim: (@MainActor () -> Void)?
    /// Runs just before the on-gun calibration screen opens; wired by the
    /// app delegate to stop serial commands that would fire the guns.
    var onWillCalibrateGuns: (@MainActor () -> Void)?
    /// Runs once the window has been closed.
    var onClose: (@MainActor () -> Void)?
    /// Runs when on-gun calibration saved; wired to aim fine-tuning.
    var onGunsCalibrated: (@MainActor () -> Void)? {
        didSet { gunCalibration.onSaved = { [weak self] in self?.onGunsCalibrated?() } }
    }

    private let statusLabel = NSTextField(labelWithString: "")
    private let tabView = NSTabView()
    private static let platformsTabID = "platforms"

    init(
        config: AppConfig,
        controlChoices: ControlChoiceCatalog,
        consoleNaming: ConsoleNaming,
        coinPricing: CoinPricing,
        arcadeCoins: ArcadeCoinReading,
        metadataSources: [AgentDescriptor],
        metadataAccounts: MetadataAccounts,
        gunCalibration: GunCalibrationClient,
        application: URL,
        fs: FileSystem,
        links: LinkOpening,
        app: AppActivating,
        updates: UpdatePreferences?,
        onApply: @escaping @MainActor (AppConfig) -> Void,
        onSyncMedia: @escaping @MainActor () -> Void
    ) {
        self.currentConfig = config
        self.consoleNaming = consoleNaming
        let consoleNames = consoleNaming.names(for: config)
        self.appearanceTab = AppearanceTabView(macRegion: consoleNaming.macRegion)
        self.featuresTab = FeaturesTabView(coinPricing: coinPricing, coins: arcadeCoins)
        self.platformsTab = PlatformsTabView(application: application, consoleNames: consoleNames)
        self.cabinetTab = CabinetTabView(catalog: controlChoices)
        self.metadataSourcesTab = MetadataSourcesTabView(
            descriptors: metadataSources,
            accounts: metadataAccounts,
            links: links,
            consoleNames: consoleNames
        )
        self.updatesTab = updates.map(UpdatesTabView.init(preferences:))
        self.gunCalibration = gunCalibration
        self.app = app
        self.links = links
        self.fs = fs
        self.onApply = onApply
        self.onSyncMedia = onSyncMedia

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "OmniEmu Preferences")
        window.minSize = NSSize(width: 860, height: 480)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent()
        loadTabs()
        fitToScreen()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows the singleton window. A closed one starts from the settings in
    /// force, so a rejected value does not reappear.
    func show(config: AppConfig) {
        currentConfig = config
        if window?.isVisible != true { loadTabs() }
        fitToScreen()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        app.activate()
    }

    /// Shows where the emulator for a console is chosen.
    func show(config: AppConfig, emulatorOf consoleKey: String) {
        show(config: config)
        tabView.selectTabViewItem(withIdentifier: Self.platformsTabID)
        platformsTab.showEmulator(of: consoleKey)
    }

    /// A setting was changed outside this window, e.g. in the Game menu.
    func configChangedElsewhere(_ config: AppConfig) {
        currentConfig = config
        featuresTab.load(config: config)
        appearanceTab.load(config: config)
    }

    /// An emulator was set up, which may have been asked for here.
    func emulatorsChangedElsewhere(_ config: AppConfig) {
        currentConfig = config
        platformsTab.load(config: config)
        showStatus(problems: executableIssues())
    }

    // MARK: - Layout

    private func buildContent() {
        guard let window else { return }

        platformsTab.delegate = self
        directoriesTab.delegate = self
        featuresTab.delegate = self
        appearanceTab.delegate = self
        cabinetTab.delegate = self
        metadataSourcesTab.delegate = self
        featuresTab.onCalibrateGuns = { [weak self] screenIndex in
            // Close the prefs window so the fullscreen overlay owns the
            // full-screen display, then launch the helper.
            self?.window?.orderOut(nil)
            self?.onWillCalibrateGuns?()
            self?.gunCalibration.start(screenIndex: screenIndex)
        }
        featuresTab.onCalibrateMAMEAim = { [weak self] in
            self?.window?.orderOut(nil)
            self?.onCalibrateMAMEAim?()
        }
        tabView.translatesAutoresizingMaskIntoConstraints = false
        // NSTabView lays out item views from its contentRect when items are
        // added. With a zero-sized frame that rect has a negative width, so
        // give it a plausible size now; constraints correct it later.
        tabView.frame = NSRect(x: 0, y: 0, width: 940, height: 520)

        let platformsItem = NSTabViewItem(identifier: Self.platformsTabID)
        platformsItem.label = String(localized: "Platforms")
        platformsItem.view = platformsTab
        tabView.addTabViewItem(platformsItem)

        let appearanceItem = NSTabViewItem(identifier: "appearance")
        appearanceItem.label = String(localized: "Appearance")
        appearanceItem.view = VerticalScrollContainer(content: appearanceTab)
        tabView.addTabViewItem(appearanceItem)

        let directoriesItem = NSTabViewItem(identifier: "directories")
        directoriesItem.label = String(localized: "Directories")
        directoriesItem.view = VerticalScrollContainer(content: directoriesTab)
        tabView.addTabViewItem(directoriesItem)

        controlsItem.label = String(localized: "Controls")
        showControlsPane()
        tabView.addTabViewItem(controlsItem)

        let featuresItem = NSTabViewItem(identifier: "features")
        featuresItem.label = String(localized: "Features")
        featuresItem.view = VerticalScrollContainer(content: featuresTab)
        tabView.addTabViewItem(featuresItem)

        metadataItem.label = String(localized: "Metadata Sources")
        metadataItem.view = VerticalScrollContainer(content: metadataSourcesTab)
        tabView.addTabViewItem(metadataItem)

        cabinetItem.label = String(localized: "Cabinet")
        cabinetItem.view = VerticalScrollContainer(content: cabinetTab)

        if let updatesTab {
            let updatesItem = NSTabViewItem(identifier: "updates")
            updatesItem.label = String(localized: "Updates")
            updatesItem.view = VerticalScrollContainer(content: updatesTab)
            tabView.addTabViewItem(updatesItem)
        }

        let footer = buildFooter()

        let container = NSView()
        container.addSubview(tabView)
        container.addSubview(footer)
        NSLayoutConstraint.activate([
            tabView.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            tabView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            tabView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            tabView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            footer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 32),
        ])
        window.contentView = container
    }

    /// The pane saves its edits itself.
    private func showControlsPane() {
        controlsPane = padLayouts?.makeControlsPane()
        controlsItem.view = controlsPane?.view ?? Self.noControlsView()
    }

    private static func noControlsView() -> NSView {
        let label = NSTextField(wrappingLabelWithString: String(localized: "Set up MAME, RetroArch, DuckStation, PCSX2, RPCS3, Dolphin or the built-in player in Platforms to choose what the buttons of gamepads and light guns do."))
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
        ])
        return view
    }

    /// Keeps the window within the visible part of its screen (menu bar
    /// and Dock excluded). Tabs scroll, so a smaller window loses nothing.
    private func fitToScreen() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let fitted = PreferencesModel.frame(window.frame, fittingIn: screen.visibleFrame, minimum: window.minSize)
        if fitted != window.frame {
            window.setFrame(fitted, display: true)
        }
    }

    private func buildFooter() -> NSView {
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(separator)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(statusLabel)

        let donationLink = LinkButton.donation(links: links)
        footer.addSubview(donationLink)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: footer.topAnchor),
            separator.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            statusLabel.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 16),
            statusLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: donationLink.leadingAnchor, constant: -12),

            donationLink.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16),
            donationLink.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
        ])
        return footer
    }

    // MARK: - Loading

    private func loadTabs() {
        platformsTab.load(config: currentConfig)
        directoriesTab.load(paths: currentConfig.paths)
        featuresTab.load(config: currentConfig)
        appearanceTab.load(config: currentConfig)
        cabinetTab.load(config: currentConfig)
        metadataSourcesTab.load(config: currentConfig)
        updatesTab?.load()
        showStatus(problems: [])
    }

    // MARK: - Applying

    /// Saves the edits and hands them to the running app. A value that is
    /// not usable is reported and keeps its old setting.
    private func applyEdits() {
        let result = PreferencesConfigBuilder.build(
            saved: currentConfig, draft: draft, directoryExists: fs.isDirectory(atPath:)
        )
        var problems = result.problems
        if !AppConfigChanges.matches(result.config, currentConfig) {
            do {
                try result.config.save(fs: fs)
            } catch {
                problems.insert(String(localized: "Settings could not be saved: \(error.localizedDescription)"), at: 0)
            }
            currentConfig = result.config
            platformsTab.stored(config: result.config)
            onApply(result.config)
            showConsoleNames()
        }
        showStatus(problems: problems + executableIssues())
    }

    /// Puts the names of the region in force on every tab.
    private func showConsoleNames() {
        let names = consoleNaming.names(for: currentConfig)
        guard names != platformsTab.consoleNames else { return }
        platformsTab.consoleNames = names
        metadataSourcesTab.consoleNames = names
        showControlsPane()
    }

    private var draft: PreferencesConfigBuilder.Draft {
        PreferencesConfigBuilder.Draft(
            platforms: platformsTab.draft.platforms,
            emulators: platformsTab.draft.emulators,
            directories: directoriesTab.draft,
            features: featuresTab.draft,
            appearance: appearanceTab.draft,
            cabinet: cabinetTab.draft,
            metadataSources: metadataSourcesTab.draft,
            consoleEmulators: platformsTab.draft.picks
        )
    }

    /// An emulator nothing runs in may be missing.
    private func executableIssues() -> [String] {
        PreferencesModel.executableIssues(
            emulators: platformsTab.draft.emulatorsInUse,
            isExecutable: fs.isExecutableFile(atPath:)
        )
    }

    private func showStatus(problems: [String]) {
        statusLabel.stringValue = problems.first ?? String(localized: "Changes apply right away.")
        statusLabel.textColor = problems.isEmpty ? .secondaryLabelColor : .systemRed
        statusLabel.toolTip = problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    /// Text counts once its field is left; closing the window or leaving it
    /// for another one leaves the field too.
    func finishTextEditing() {
        guard let window, let editor = window.firstResponder as? NSText, editor.isFieldEditor else { return }
        (editor.delegate as? NSTableView)?.commitCellEdit()
        window.makeFirstResponder(nil)
    }

    private func presentAlert(title: String, message: String, style: NSAlert.Style = .warning) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }

    // MARK: - Tab delegates

    func platformsTabChanged() { applyEdits() }
    func directoriesTabChanged() { applyEdits() }
    func featuresTabChanged() { applyEdits() }
    func appearanceTabChanged() { applyEdits() }
    func cabinetTabChanged() { applyEdits() }
    func metadataSourcesTabChanged() { applyEdits() }
    func directoriesTabSyncMedia() { onSyncMedia() }

    func featuresTabRejectedCalibration(message: String) {
        presentAlert(title: String(localized: "Cannot start calibration"), message: message, style: .warning)
    }

    func platformsTabChooseExecutable(initialPath: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose the emulator executable")
        let current = PreferencesModel.expandPath(initialPath)
        if !current.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: current).deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    func platformsTabChooseBIOS(message: String) -> [URL] {
        BIOSOpenPanel.choose(message: message)
    }

    func platformsTabConfirmEmptied(platform: String, defaultFolder: String) -> EmptiedFoldersChoice {
        let alert = NSAlert()
        alert.messageText = String(localized: "\(platform) has no game folders")
        alert.informativeText = String(localized: "When you drag in a \(platform) game, OmniEmu will use the default folder:\n\(defaultFolder)\n\nNo files were deleted.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Choose Folder…"))
        return alert.runModal() == .alertSecondButtonReturn ? .chooseFolder : .leaveEmpty
    }

    func platformsTabChooseDirectories(message: String, startingAt path: String?) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Add")
        panel.message = message
        if let path, !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: PreferencesModel.expandPath(path))
        }
        return panel.runModal() == .OK ? panel.urls : []
    }
}

// MARK: - NSWindowDelegate

extension PreferencesWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        featuresTab.showCoins()
    }

    func windowDidResignKey(_ notification: Notification) {
        finishTextEditing()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        finishTextEditing()
        return true
    }
}
