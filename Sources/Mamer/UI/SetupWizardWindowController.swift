import AppKit

/// First-launch setup wizard. Explains that emulators, game files and BIOS
/// files must already be installed, detects what is on the machine, lets
/// the user pick which emulators Mamer uses, then sets up light guns (the
/// driver, the watchdog and Input Monitoring). The light gun page can be
/// skipped only while no gun is plugged in. The result is saved to the
/// config, marking setup complete so the wizard never shows again.
@MainActor
final class SetupWizardWindowController: NSWindowController {
    private let baseConfig: AppConfig
    private let fs: FileSystem
    private let home: URL
    /// The running Mamer.app, which some emulators ship inside.
    private let application: URL
    private let installers: EmulatorInstallerCatalog
    private let onComplete: @MainActor (AppConfig) -> Void
    /// Tells the user the setup could not be saved; injectable so tests do
    /// not block on a modal alert.
    private let presentSaveFailure: @MainActor (Error) -> Void
    private let lightGuns: LightGunSetupController

    private struct Row {
        let backend: EmulatorBackend
        var config: EmulatorConfig?
        var selected: Bool
        var status: String

        var id: String { backend.id }
    }

    private var rows: [Row] = []
    /// Emulators whose binary the user picked, overriding detection.
    private var chosen: [String: EmulatorConfig] = [:]
    /// Choices the user unchecked; re-detection keeps them unchecked.
    private var previouslyUnchecked: Set<String> = []

    private enum Page {
        case welcome
        case emulators
        case lightGuns
    }

    private let pageContainer = NSView()
    private var welcomePage: NSView!
    private var emulatorsPage: NSView!
    private let lightGunsPage = LightGunSetupPageView()
    private var currentPage: Page = .welcome
    private let continueButton = NSButton()
    private let backButton = NSButton()
    private let emulatorsContinueButton = NSButton()

    init(
        config: AppConfig,
        fs: FileSystem,
        home: URL,
        application: URL,
        installers: EmulatorInstallerCatalog,
        presentSaveFailure: @escaping @MainActor (Error) -> Void = SetupWizardWindowController.presentSaveFailureAlert,
        lightGuns: LightGunSetupController,
        onComplete: @escaping @MainActor (AppConfig) -> Void
    ) {
        self.baseConfig = config
        self.fs = fs
        self.home = home
        self.application = application
        self.installers = installers
        self.presentSaveFailure = presentSaveFailure
        self.lightGuns = lightGuns
        self.onComplete = onComplete

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mamer Setup"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        welcomePage = buildWelcome()
        buildContent()
        rebuildEmulatorsPage()
        installers.all.forEach { $0.addObserver { [weak self] in self?.rebuildEmulatorsPage() } }
        wireLightGunsPage()
        show(.welcome)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - Layout

    private func buildContent() {
        guard let window else { return }

        pageContainer.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(pageContainer)
        NSLayoutConstraint.activate([
            pageContainer.topAnchor.constraint(equalTo: content.topAnchor),
            pageContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            pageContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            pageContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    private func view(for page: Page) -> NSView {
        switch page {
        case .welcome: return welcomePage
        case .emulators: return emulatorsPage
        case .lightGuns: return lightGunsPage
        }
    }

    private func show(_ page: Page) {
        guard let window else { return }
        view(for: currentPage).removeFromSuperview()
        currentPage = page
        let pageView = view(for: page)
        pageContainer.addSubview(pageView)
        pin(pageView, to: pageContainer)
        switch page {
        case .welcome: window.title = "Mamer Setup"
        case .emulators: window.title = "Choose Emulators"
        case .lightGuns: window.title = "Light Guns"
        }
        // Approvals in System Settings and guns being plugged in arrive
        // without notification: poll only while the page is on screen.
        if page == .lightGuns {
            lightGuns.startMonitoring()
        } else {
            lightGuns.stopMonitoring()
        }
    }

    private func pin(_ view: NSView, to container: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    // MARK: - Welcome page

    private func buildWelcome() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "Welcome to Mamer")
        title.font = .systemFont(ofSize: 26, weight: .bold)

        let body = NSTextField(wrappingLabelWithString: """
        Mamer is a launcher for emulators you already have installed.
        It does not include game files or BIOS files. MAME is the one
        emulator Mamer can download and set up for you.

        Before you continue, make sure:

        • Your other emulators are installed and run games on their own
        • Each emulator is set up with the BIOS files it needs
        • Your game folders are organized somewhere on this Mac
          (or an attached drive)

        Mamer will now detect the emulators on this Mac and pick up
        their game folders automatically.
        """)
        body.font = .systemFont(ofSize: 14)

        continueButton.title = "Continue"
        continueButton.keyEquivalent = "\r"
        continueButton.bezelStyle = .rounded
        continueButton.target = self
        continueButton.action = #selector(continueTapped)

        let stack = NSStackView(views: [title, body, continueButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 36),
            body.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
        ])
        return container
    }

    // MARK: - Emulators page

    /// Rebuilds the page from current detection state, preserving the user's
    /// unchecked choices.
    private func rebuildEmulatorsPage() {
        rows = detect()
        let page = makeEmulatorsPage()
        let wasVisible = currentPage == .emulators && emulatorsPage?.superview != nil
        emulatorsPage?.removeFromSuperview()
        emulatorsPage = page
        if wasVisible {
            pageContainer.addSubview(emulatorsPage)
            pin(emulatorsPage, to: pageContainer)
        }
    }

    private func detect() -> [Row] {
        let detected = EmulatorDetector.detect(fs: fs, home: home, application: application)
        let byID = Dictionary(detected.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            .merging(chosen) { _, chosen in chosen }

        return EmulatorProviderFactory.knownBackends.map { backend in
            let config = byID[backend.id]
            let status: String
            if let config {
                let folderCount = config.mediaDirectories.count
                if folderCount > 0 {
                    status = "\(folderCount) game folder\(folderCount == 1 ? "" : "s") found"
                } else {
                    status = "Found, but no game folders configured"
                }
            } else {
                status = installStatus(of: backend) ?? backend.detection?.missingStatus ?? EmulatorDetection.usualMissingStatus
            }
            return Row(
                backend: backend,
                config: config,
                selected: config != nil && !previouslyUnchecked.contains(backend.id),
                status: status
            )
        }
    }

    /// What setting up Mamer's own copy came to; nil when it was not tried.
    private func installStatus(of backend: EmulatorBackend) -> String? {
        guard let installer = installers.installer(for: backend.id) else { return nil }
        switch installer.state {
        case .missing, .installed: return nil
        case .installing, .failed: return EmulatorInstallOffer(installer, executableInUse: nil).text
        }
    }

    private func makeEmulatorsPage() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "Detected emulators")
        title.font = .systemFont(ofSize: 22, weight: .bold)

        let subtitle = NSTextField(wrappingLabelWithString: "Choose the emulators Mamer should use. Missing ones can be installed later and set up in Preferences → Platforms.")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor

        let rowStack = NSStackView()
        rowStack.orientation = .vertical
        rowStack.alignment = .leading
        rowStack.spacing = 12
        for row in rows {
            rowStack.addArrangedSubview(makeRowView(for: row))
        }

        let rescanButton = NSButton(title: "Rescan", target: self, action: #selector(rescanTapped))
        rescanButton.bezelStyle = .rounded

        backButton.title = "Back"
        backButton.bezelStyle = .rounded
        backButton.target = self
        backButton.action = #selector(backTapped)

        emulatorsContinueButton.title = "Continue"
        emulatorsContinueButton.keyEquivalent = "\r"
        emulatorsContinueButton.bezelStyle = .rounded
        emulatorsContinueButton.target = self
        emulatorsContinueButton.action = #selector(emulatorsContinueTapped)

        let footer = NSStackView(views: [rescanButton, NSView(), backButton, emulatorsContinueButton])
        footer.orientation = .horizontal
        footer.spacing = 12
        footer.distribution = .fill

        let stack = NSStackView(views: [title, subtitle, rowStack, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 28),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            subtitle.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
        ])
        return container
    }

    private func makeRowView(for row: Row) -> NSView {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 6
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.translatesAutoresizingMaskIntoConstraints = false

        let checkbox = NSButton(checkboxWithTitle: row.backend.displayName, target: self, action: #selector(checkboxToggled(_:)))
        checkbox.state = row.selected ? .on : .off
        checkbox.isEnabled = row.config != nil
        checkbox.identifier = NSUserInterfaceItemIdentifier(row.id)
        checkbox.font = .systemFont(ofSize: 14, weight: .semibold)

        let status = NSTextField(labelWithString: row.status)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let config = row.config {
            status.toolTip = config.executable
        } else {
            status.toolTip = row.status
        }

        let trailing: NSView
        if row.backend.detection?.installation != nil, row.config == nil {
            let button = NSButton(title: "Choose…", target: self, action: #selector(chooseTapped(_:)))
            button.bezelStyle = .rounded
            button.identifier = NSUserInterfaceItemIdentifier(row.id)
            trailing = NSStackView(views: [installButton(for: row), button].compactMap { $0 })
        } else {
            trailing = NSView()
        }

        let stack = NSStackView(views: [checkbox, status, trailing])
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        box.contentView = stack
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
        ])
        return box
    }

    /// Nil when Mamer cannot set the emulator up.
    private func installButton(for row: Row) -> NSButton? {
        guard let installer = installers.installer(for: row.id) else { return nil }
        let offer = EmulatorInstallOffer(installer, executableInUse: nil)
        guard let title = offer.button else { return nil }
        let button = NSButton(title: title, target: self, action: #selector(installTapped(_:)))
        button.bezelStyle = .rounded
        button.identifier = NSUserInterfaceItemIdentifier(row.id)
        button.toolTip = offer.text
        return button
    }

    // MARK: - Light guns page

    private func wireLightGunsPage() {
        lightGunsPage.onBack = { [weak self] in self?.show(.emulators) }
        lightGunsPage.onSkip = { [weak self] in self?.skipLightGuns() }
        lightGunsPage.onFinish = { [weak self] in self?.finish() }
        lightGunsPage.onEnabledChanged = { [weak self] in self?.lightGuns.setUserEnabled($0) }
        lightGunsPage.onAction = { [weak self] in self?.lightGuns.perform($0) }
        lightGuns.onChange = { [weak self] in self?.lightGunsPage.render($0) }
        lightGunsPage.render(lightGuns.status)
    }

    // MARK: - Actions

    @objc private func continueTapped() {
        rebuildEmulatorsPage()
        show(.emulators)
    }

    @objc private func backTapped() {
        show(.welcome)
    }

    @objc private func emulatorsContinueTapped() {
        show(.lightGuns)
    }

    @objc private func rescanTapped() {
        rebuildEmulatorsPage()
    }

    @objc private func checkboxToggled(_ sender: NSButton) {
        let id = sender.identifier?.rawValue ?? ""
        setEmulator(id, selected: sender.state == .on)
    }

    /// Records a checkbox choice. `previouslyUnchecked` is what Finish and
    /// re-detection read; the row mirrors it.
    func setEmulator(_ id: String, selected: Bool) {
        if selected {
            previouslyUnchecked.remove(id)
        } else {
            previouslyUnchecked.insert(id)
        }
        if let index = rows.firstIndex(where: { $0.id == id }) {
            rows[index].selected = selected && rows[index].config != nil
        }
    }

    @objc private func installTapped(_ sender: NSButton) {
        sender.identifier.flatMap { installers.installer(for: $0.rawValue) }?.install()
    }

    @objc private func chooseTapped(_ sender: NSButton) {
        guard let backend = rows.first(where: { $0.id == sender.identifier?.rawValue })?.backend else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose the \(backend.displayName) executable"
        panel.prompt = "Use this \(backend.displayName)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        chosen[backend.id] = EmulatorDetector.config(for: backend, executable: url.path)
        previouslyUnchecked.remove(backend.id)
        rebuildEmulatorsPage()
    }

    /// Finishes without light guns. Offered only while no gun is plugged in.
    func skipLightGuns() {
        guard lightGuns.status.canSkip else { return }
        save(lightGunsEnabled: false)
    }

    /// Finishes with the light gun choice on the page. With a gun plugged
    /// in, refuses until every light gun step is done.
    func finish() {
        guard lightGuns.status.canFinish else { return }
        save(lightGunsEnabled: lightGuns.status.enabled)
    }

    /// Saves the choices and hands the config on. A failed save keeps the
    /// wizard open: completing anyway would silently discard the setup and
    /// show the wizard again on the next launch.
    private func save(lightGunsEnabled: Bool) {
        let choices = SetupSelection.choices(
            detected: rows.map { (id: $0.id, config: $0.config) },
            unchecked: previouslyUnchecked
        )
        let updated = SetupSelection.apply(
            base: baseConfig,
            selected: choices.selected,
            disabledIDs: choices.disabledIDs,
            lightGunsEnabled: lightGunsEnabled
        )
        do {
            try updated.save(fs: fs)
        } catch {
            NSLog("Setup wizard failed to save config: %@", error.localizedDescription)
            presentSaveFailure(error)
            return
        }
        lightGuns.stopMonitoring()
        // Finish first: closing the wizard while it is the only window
        // would terminate the app (last-window-closed policy) before the
        // main window exists.
        onComplete(updated)
        close()
    }

    static func presentSaveFailureAlert(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Could not save your setup"
        alert.informativeText = "\(error.localizedDescription)\n\nFix the problem and click Finish again."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// Folds the wizard's choices into the config. Pure so the mapping is
/// testable without UI.
enum SetupSelection {
    /// Splits the detected backends by the user's current checkbox state.
    /// Only emulators the user saw and unchecked are disabled, so a backend
    /// installed later is still picked up by auto-detection.
    nonisolated static func choices(
        detected: [(id: String, config: EmulatorConfig?)],
        unchecked: Set<String>
    ) -> (selected: [EmulatorConfig], disabledIDs: [String]) {
        var selected: [EmulatorConfig] = []
        var disabledIDs: [String] = []
        for entry in detected {
            guard let config = entry.config else { continue }
            if unchecked.contains(entry.id) {
                disabledIDs.append(entry.id)
            } else {
                selected.append(config)
            }
        }
        return (selected, disabledIDs)
    }

    /// Keeps the selected emulator configs, records detected-but-unchecked
    /// backends as disabled so auto-detection does not resurrect them,
    /// turns the light gun pipeline on when set up, and marks setup
    /// complete so the wizard never shows again. Skipping light guns leaves
    /// the saved light gun setting alone.
    nonisolated static func apply(
        base: AppConfig,
        selected: [EmulatorConfig],
        disabledIDs: [String],
        lightGunsEnabled: Bool = false
    ) -> AppConfig {
        var config = base
        // On first launch the platforms are those of everything detected.
        if !base.setupCompleted { config.platforms = [] }
        config.emulators = selected
        config.adoptFolders()
        config.disabledEmulatorIDs = Array(Set(config.disabledEmulatorIDs).union(disabledIDs)).sorted()
        if lightGunsEnabled {
            config.gunDaemonEnabled = true
        }
        config.setupCompleted = true
        return config
    }
}
