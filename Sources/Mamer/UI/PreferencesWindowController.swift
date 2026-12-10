import AppKit

/// Programmatic AppKit preferences window. Coordinates the three tab views,
/// owns the draft/apply/revert lifecycle, and stays out of per-tab UI: each
/// tab owns its controls and reports edits upward, so this controller only
/// changes when window policy changes.
@MainActor
final class PreferencesWindowController: NSWindowController, GameSourcesTabViewDelegate, DirectoriesTabViewDelegate, FeaturesTabViewDelegate, ControllersTabViewDelegate {
    private let onApply: @MainActor (AppConfig) -> Void
    private let onSyncMedia: @MainActor () -> Void

    private var savedConfig: AppConfig
    private var isDirty = false

    private let sourcesTab = GameSourcesTabView()
    private let directoriesTab = DirectoriesTabView()
    private let controllersTab = ControllersTabView()
    private let featuresTab = FeaturesTabView()

    /// Spawns the calibration helper on demand; the helper exits with
    /// Mamer via the notification on terminate.
    private let gunCalibration = GunCalibrationClient()

    /// Runs the MAME input probe in the background and completes on the
    /// main actor. Wired by the app delegate, which owns the MAME
    /// executable and the library used to pick a probe game.
    var onDetectDevices: ((@escaping (Result<[MAMEInputListParser.Device], Error>) -> Void) -> Void)?
    /// Scans the USB HID bus for gun identity. Wired by the app delegate,
    /// which owns the persisted player classifications and the
    /// virtual-HID mode flag.
    var onScanGuns: ((@escaping ([DetectedGun]) -> Void) -> Void)?
    /// Opens Mamer's aim-calibration overlay; wired by the app delegate.
    var onCalibrateMAMEAim: (@MainActor () -> Void)?
    /// Runs just before the on-gun calibration screen opens; wired by the
    /// app delegate to stop serial commands that would fire the guns.
    var onWillCalibrateGuns: (@MainActor () -> Void)?
    /// Runs when on-gun calibration saved; wired to aim fine-tuning.
    var onGunsCalibrated: (@MainActor () -> Void)? {
        didSet { gunCalibration.onSaved = { [weak self] in self?.onGunsCalibrated?() } }
    }

    private let saveStatusLabel = NSTextField(labelWithString: "")

    init(config: AppConfig, onApply: @escaping @MainActor (AppConfig) -> Void, onSyncMedia: @escaping @MainActor () -> Void) {
        self.savedConfig = config
        self.onApply = onApply
        self.onSyncMedia = onSyncMedia

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mamer Preferences"
        window.minSize = NSSize(width: 860, height: 640)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent()
        loadFromSavedConfig()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows the singleton window. When it was closed, the draft is reloaded
    /// from the current app config so discarded edits do not reappear.
    func show(config: AppConfig) {
        savedConfig = config
        if window?.isVisible != true {
            loadFromSavedConfig()
        }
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
        directoriesItem.view = directoriesTab
        tabView.addTabViewItem(directoriesItem)

        let controllersItem = NSTabViewItem(identifier: "controllers")
        controllersItem.label = "Controllers"
        controllersItem.view = controllersTab
        tabView.addTabViewItem(controllersItem)

        let featuresItem = NSTabViewItem(identifier: "features")
        featuresItem.label = "Features"
        featuresItem.view = featuresTab
        tabView.addTabViewItem(featuresItem)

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
        let supportPath = directoriesTab.supportPath
        let cachePath = directoriesTab.cachePath
        guard !supportPath.isEmpty else {
            throw PreferencesModel.ValidationError(message: "Support directory cannot be empty.")
        }
        guard !cachePath.isEmpty else {
            throw PreferencesModel.ValidationError(message: "Cache directory cannot be empty.")
        }

        let paths = AppPaths(
            supportDirectory: URL(fileURLWithPath: supportPath, isDirectory: true),
            cacheDirectory: URL(fileURLWithPath: cachePath, isDirectory: true)
        )
        let recoil = try PreferencesModel.recoilConfig(
            enabled: featuresTab.recoilEnabled,
            host: featuresTab.recoilHost,
            portText: featuresTab.recoilPort,
            existing: savedConfig.recoil
        )
        let sinden = try PreferencesModel.sindenBorderConfig(
            enabled: featuresTab.sindenEnabled,
            thicknessText: featuresTab.sindenThickness,
            existing: savedConfig.sindenBorder
        )
        let mameMappings = try PreferencesModel.mameMappingsConfig(
            gunP1Text: controllersTab.gunP1Device,
            gunP2Text: controllersTab.gunP2Device,
            gunStickP1Text: controllersTab.gunStickP1Device,
            gunStickP2Text: controllersTab.gunStickP2Device,
            fightP1Text: featuresTab.fightP1Joy,
            fightP2Text: featuresTab.fightP2Joy,
            gamepadP1Text: featuresTab.gamepadP1Joy,
            gamepadP2Text: featuresTab.gamepadP2Joy,
            existing: savedConfig.mameMappings
        )
        let screenIndex = try PreferencesModel.cabinetScreenIndex(featuresTab.cabinetScreen)

        // Removed emulators join the disabled list so auto-detection does
        // not resurrect them on the next launch.
        let draftEmulators = sourcesTab.emulators
        let draftIDs = Set(draftEmulators.map(\.id))
        let disabledEmulatorIDs = Set(savedConfig.disabledEmulatorIDs)
            .union(savedConfig.emulators.map(\.id).filter { !draftIDs.contains($0) })
            .sorted()

        return AppConfig(
            emulators: draftEmulators.map { PreferencesModel.normalizedEmulator($0) },
            disabledEmulatorIDs: disabledEmulatorIDs,
            cabinetScreenIndex: screenIndex,
            downloadArtwork: featuresTab.downloadArtwork,
            pinSystemCursor: featuresTab.pinSystemCursor,
            gunDaemonEnabled: featuresTab.gunDaemonEnabled,
            gunCursorEnabled: featuresTab.gunCursorEnabled,
            thumbnailSystems: savedConfig.thumbnailSystems,
            recoil: recoil,
            sindenBorder: sinden,
            gunMAME: nil,
            mameMappings: mameMappings,
            reaperBindings: controllersTab.reaperBindings,
            paths: paths
        )
    }

    private func executableIssues() -> [String] {
        sourcesTab.emulators.compactMap { emulator in
            let path = PreferencesModel.expandPath(emulator.executable)
            if path.isEmpty {
                return "\(emulator.displayName): no executable selected"
            }
            guard FileManager.default.isExecutableFile(atPath: path) else {
                return "\(emulator.displayName): \(path) is missing or not executable"
            }
            return nil
        }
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
    func directoriesTabSyncMedia() { onSyncMedia() }

    /// Forwards the probe request and delivers the result on the main actor,
    /// whatever queue the app delegate's closure completes on.
    private func detectDevices(completion: @escaping (Result<[MAMEInputListParser.Device], Error>) -> Void) {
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
    func windowShouldClose(_ sender: NSWindow) -> Bool {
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
