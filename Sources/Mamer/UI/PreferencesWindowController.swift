import AppKit

/// Programmatic AppKit preferences window. Coordinates the three tab views,
/// owns the draft/apply/revert lifecycle, and stays out of per-tab UI: each
/// tab owns its controls and reports edits upward, so this controller only
/// changes when window policy changes.
@MainActor
final class PreferencesWindowController: NSWindowController, GameSourcesTabViewDelegate, DirectoriesTabViewDelegate, FeaturesTabViewDelegate, ControllersTabViewDelegate, CabinetTabViewDelegate, MetadataSourcesTabViewDelegate {
    private let onApply: @MainActor (AppConfig) -> Void
    private let onSyncMedia: @MainActor () -> Void

    private var savedConfig: AppConfig
    private var isDirty = false

    private let sourcesTab = GameSourcesTabView()
    private let directoriesTab = DirectoriesTabView()
    private let controllersTab = ControllersTabView()
    private let featuresTab = FeaturesTabView()
    private let cabinetTab: CabinetTabView
    private let metadataSourcesTab: MetadataSourcesTabView

    /// Spawns the calibration helper on demand; the helper exits with
    /// Mamer via the notification on terminate.
    private let gunCalibration = GunCalibrationClient()

    /// Runs the MAME input probe in the background and completes on the
    /// main actor. Wired by the app delegate, which owns the MAME
    /// executable and the library used to pick a probe game.
    var onDetectDevices: ((@escaping @Sendable (Result<[MAMEInputListParser.Device], Error>) -> Void) -> Void)?
    /// Scans the USB HID bus for gun identity. Wired by the app delegate,
    /// which owns the persisted player classifications and the
    /// virtual-HID mode flag.
    var onScanGuns: ((@escaping ([DetectedGun]) -> Void) -> Void)?
    /// The per-game MAME control overrides the Controllers tab lists
    /// beside the global controls; wired by the app delegate once the
    /// library services exist.
    var perGameMAMEOverrides: (() -> [String: MAMEGameMapping])? {
        didSet { controllersTab.perGameOverrides = perGameMAMEOverrides }
    }
    /// Fills the Controls tab; wired by the app delegate once the library
    /// services exist.
    var padLayouts: PadLayoutPresenter? {
        didSet { showControlsPane() }
    }
    private var controlsPane: ControlsPaneController?
    private let controlsItem = NSTabViewItem(identifier: "controls")
    /// Opens Mamer's aim-calibration overlay; wired by the app delegate.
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

    private let saveStatusLabel = NSTextField(labelWithString: "")

    init(
        config: AppConfig,
        controlChoices: ControlChoiceCatalog,
        metadataAccounts: MetadataAccounts,
        onApply: @escaping @MainActor (AppConfig) -> Void,
        onSyncMedia: @escaping @MainActor () -> Void
    ) {
        self.savedConfig = config
        self.cabinetTab = CabinetTabView(catalog: controlChoices)
        self.metadataSourcesTab = MetadataSourcesTabView(
            descriptors: MetadataAgentCatalog.standard().descriptors,
            accounts: metadataAccounts
        )
        self.onApply = onApply
        self.onSyncMedia = onSyncMedia

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mamer Preferences"
        window.minSize = NSSize(width: 860, height: 480)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent()
        loadFromSavedConfig()
        fitToScreen()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows the singleton window. When it was closed, the draft is reloaded
    /// from the current app config so discarded edits do not reappear.
    /// Unsaved edits hidden by a calibration round trip are kept.
    func show(config: AppConfig) {
        savedConfig = config
        if PreferencesModel.shouldReloadDraft(windowVisible: window?.isVisible == true, isDirty: isDirty) {
            loadFromSavedConfig()
        }
        fitToScreen()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Layout

    private func buildContent() {
        guard let window else { return }

        sourcesTab.delegate = self
        directoriesTab.delegate = self
        controllersTab.delegate = self
        featuresTab.delegate = self
        cabinetTab.delegate = self
        metadataSourcesTab.delegate = self
        featuresTab.onCalibrateGuns = { [weak self] screenIndex in
            // Close the prefs window so the fullscreen overlay owns the
            // cabinet screen, then launch the helper.
            self?.window?.orderOut(nil)
            self?.onWillCalibrateGuns?()
            self?.gunCalibration.start(screenIndex: screenIndex)
        }
        featuresTab.onCalibrateMAMEAim = { [weak self] in
            self?.window?.orderOut(nil)
            self?.onCalibrateMAMEAim?()
        }
        controllersTab.onDetectDevices = { [weak self] completion in
            self?.detectDevices(completion: completion)
        }
        controllersTab.onScanGuns = { [weak self] completion in
            self?.scanGuns(completion: completion)
        }
        let tabView = NSTabView()
        tabView.translatesAutoresizingMaskIntoConstraints = false
        // NSTabView lays out item views from its contentRect when items are
        // added. With a zero-sized frame that rect has a negative width, so
        // give it a plausible size now; constraints correct it later.
        tabView.frame = NSRect(x: 0, y: 0, width: 940, height: 520)

        let sourcesItem = NSTabViewItem(identifier: "sources")
        sourcesItem.label = "Game Sources"
        sourcesItem.view = sourcesTab
        tabView.addTabViewItem(sourcesItem)

        let directoriesItem = NSTabViewItem(identifier: "directories")
        directoriesItem.label = "Directories"
        directoriesItem.view = VerticalScrollContainer(content: directoriesTab)
        tabView.addTabViewItem(directoriesItem)

        controlsItem.label = "Controls"
        showControlsPane()
        tabView.addTabViewItem(controlsItem)

        let controllersItem = NSTabViewItem(identifier: "controllers")
        controllersItem.label = "Light Guns & MAME"
        controllersItem.view = controllersTab
        tabView.addTabViewItem(controllersItem)

        let featuresItem = NSTabViewItem(identifier: "features")
        featuresItem.label = "Features"
        featuresItem.view = VerticalScrollContainer(content: featuresTab)
        tabView.addTabViewItem(featuresItem)

        let metadataItem = NSTabViewItem(identifier: "metadataSources")
        metadataItem.label = "Metadata Sources"
        metadataItem.view = VerticalScrollContainer(content: metadataSourcesTab)
        tabView.addTabViewItem(metadataItem)

        let cabinetItem = NSTabViewItem(identifier: "cabinet")
        cabinetItem.label = "Cabinet"
        cabinetItem.view = VerticalScrollContainer(content: cabinetTab)
        tabView.addTabViewItem(cabinetItem)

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
            footer.heightAnchor.constraint(equalToConstant: 52),
        ])
        window.contentView = container
    }

    /// The pane saves its edits itself, apart from this window's draft.
    private func showControlsPane() {
        controlsPane = padLayouts?.makeControlsPane()
        controlsItem.view = controlsPane?.view ?? Self.noControlsView()
    }

    private static func noControlsView() -> NSView {
        let label = NSTextField(wrappingLabelWithString: "Set up MAME, RetroArch, DuckStation, PCSX2, RPCS3 or Dolphin in Game Sources to choose what gamepad buttons do.")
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

        saveStatusLabel.font = .systemFont(ofSize: 11)
        saveStatusLabel.textColor = .secondaryLabelColor
        saveStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(saveStatusLabel)

        let revertButton = NSButton(title: "Revert", target: self, action: #selector(revertClicked(_:)))
        revertButton.bezelStyle = .rounded
        revertButton.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(revertButton)

        let saveButton = NSButton(title: "Apply & Save", target: self, action: #selector(saveClicked(_:)))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(saveButton)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: footer.topAnchor),
            separator.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            saveStatusLabel.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 16),
            saveStatusLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            saveStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: saveButton.leadingAnchor, constant: -12),

            saveButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16),
            saveButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),

            revertButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
            revertButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
        ])
        return footer
    }

    // MARK: - Loading

    private func loadFromSavedConfig() {
        sourcesTab.setEmulators(savedConfig.emulators)
        directoriesTab.load(paths: savedConfig.paths)
        controllersTab.load(config: savedConfig)
        featuresTab.load(config: savedConfig)
        cabinetTab.load(config: savedConfig)
        metadataSourcesTab.load(config: savedConfig)
        setDirty(false)
    }

    private func markDirty() {
        setDirty(true)
    }

    private func setDirty(_ dirty: Bool) {
        isDirty = dirty
        window?.isDocumentEdited = dirty
        saveStatusLabel.stringValue = dirty ? "Unsaved changes" : "No unsaved changes"
    }

    // MARK: - Saving

    @objc private func saveClicked(_ sender: Any?) {
        if saveDraft() {
            saveStatusLabel.stringValue = "Saved"
        }
    }

    @discardableResult
    private func saveDraft() -> Bool {
        _ = window?.makeFirstResponder(nil)

        let issues = executableIssues()
        if !issues.isEmpty && !confirmSavingIssues(issues) {
            return false
        }

        do {
            let config = try buildConfig()
            try config.save()
            savedConfig = config
            sourcesTab.setEmulators(config.emulators)
            setDirty(false)
            saveStatusLabel.stringValue = "Saved"
            onApply(config)
            return true
        } catch {
            presentAlert(
                title: "Could not save preferences",
                message: error.localizedDescription,
                style: .critical
            )
            return false
        }
    }

    private func buildConfig() throws -> AppConfig {
        try PreferencesConfigBuilder.build(
            saved: savedConfig,
            draft: PreferencesConfigBuilder.Draft(
                emulators: sourcesTab.emulators,
                directories: directoriesTab.draft,
                features: featuresTab.draft,
                controllers: controllersTab.draft,
                cabinet: cabinetTab.draft,
                metadataSources: metadataSourcesTab.draft
            )
        )
    }

    private func executableIssues() -> [String] {
        PreferencesModel.executableIssues(
            emulators: sourcesTab.emulators,
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) }
        )
    }

    private func confirmSavingIssues(_ issues: [String]) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Some game sources have no usable executable"
        alert.informativeText = issues.joined(separator: "\n") + "\n\nSave anyway? You can fix these paths later."
        alert.addButton(withTitle: "Save Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func revertClicked(_ sender: Any?) {
        loadFromSavedConfig()
        saveStatusLabel.stringValue = "Reverted to saved settings"
    }

    private func presentAlert(title: String, message: String, style: NSAlert.Style = .warning) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Tab delegates

    func sourcesTabMarkDirty() { markDirty() }
    func directoriesTabMarkDirty() { markDirty() }
    func controllersTabMarkDirty() { markDirty() }
    func featuresTabMarkDirty() { markDirty() }
    func cabinetTabMarkDirty() { markDirty() }
    func metadataSourcesTabMarkDirty() { markDirty() }
    func directoriesTabSyncMedia() { onSyncMedia() }

    func featuresTabRejectedCalibration(message: String) {
        presentAlert(title: "Cannot start calibration", message: message, style: .warning)
    }

    /// Forwards the probe request and delivers the result on the main actor,
    /// whatever queue the app delegate's closure completes on.
    private func detectDevices(completion: @escaping @MainActor (Result<[MAMEInputListParser.Device], Error>) -> Void) {
        guard let onDetectDevices else {
            completion(.failure(NSError(domain: "Mamer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Device detection is not available."])))
            return
        }
        onDetectDevices { result in
            Task { @MainActor in completion(result) }
        }
    }

    /// Forwards the gun scan and delivers the result on the main actor,
    /// whatever queue the app delegate's closure completes on.
    private func scanGuns(completion: @escaping ([DetectedGun]) -> Void) {
        guard let onScanGuns else {
            completion([])
            return
        }
        onScanGuns { guns in
            Task { @MainActor in completion(guns) }
        }
    }

    func sourcesTabConfirmExecutableBeforeAdd(_ path: String) -> Bool {
        if !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
            return true
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        if path.isEmpty {
            alert.messageText = "No executable selected"
            alert.informativeText = "Mamer can add this game source, but it will not scan or launch until you set an executable path."
        } else {
            alert.messageText = "Executable not found"
            alert.informativeText = "\(path) does not exist or is not executable. Add the source anyway?"
        }
        alert.addButton(withTitle: "Add Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func sourcesTabConfirmDuplicateBackend(_ backendID: String) -> Bool {
        guard sourcesTab.emulators.contains(where: { $0.id == backendID }) else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Duplicate backend id"
        alert.informativeText = "Another game source already uses the “\(backendID)” backend. Mamer allows this, but both entries share the same backend id and the library will merge them."
        alert.addButton(withTitle: "Add Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func sourcesTabChooseExecutable(initialPath: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the emulator executable"
        let current = PreferencesModel.expandPath(initialPath)
        if !current.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: current).deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    func sourcesTabChooseDirectories(message: String, startingAt path: String?) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        panel.prompt = "Add"
        panel.message = message
        if let path, !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: PreferencesModel.expandPath(path))
        }
        return panel.runModal() == .OK ? panel.urls : []
    }

    func sourcesTabPresentAlert(title: String, message: String, style: NSAlert.Style) {
        presentAlert(title: title, message: message, style: style)
    }
}

// MARK: - NSWindowDelegate

extension PreferencesWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // A table cell marks the window dirty only once its edit is stored.
        ((sender.firstResponder as? NSText)?.delegate as? NSTableView)?.commitCellEdit()
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Save changes before closing?"
        alert.informativeText = "Your preference changes have not been saved."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveDraft()
        case .alertSecondButtonReturn:
            setDirty(false)
            return true
        default:
            return false
        }
    }
}
