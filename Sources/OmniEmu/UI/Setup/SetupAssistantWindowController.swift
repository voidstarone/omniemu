import AppKit

/// The first-launch setup assistant, after OpenEmu's: an intro, a welcome,
/// the emulators and cores to use, light guns, and a last word before the
/// library opens. Downloads start when the list is left and go on in the
/// background. The result is saved to the config, marking setup complete so
/// the assistant never shows again.
@MainActor
final class SetupAssistantWindowController: NSWindowController {
    /// How the assistant moves.
    struct Motion {
        /// Nil skips the intro.
        var intro: TimeInterval?
        var isReduced = false

        static func standard(isReduced: Bool) -> Motion {
            Motion(intro: isReduced ? 1.5 : 5, isReduced: isReduced)
        }
    }

    private static let size = NSSize(width: 830, height: 510)

    private(set) var step: SetupStep = .intro

    private let baseConfig: AppConfig
    private let fs: FileSystem
    private let choices: SetupChoices
    /// Nil leaves out the light gun screen.
    private let lightGuns: LightGunSetupController?
    private let motion: Motion
    /// Tells the user the setup could not be saved; injectable so tests do
    /// not block on a modal alert.
    private let presentSaveFailure: @MainActor (Error) -> Void
    private let onComplete: @MainActor (AppConfig) -> Void

    /// Holds the screen being shown.
    private let stage = NSView()
    private let transition = CATransition()
    private let downloads = SetupDownloadsView()
    private let introView = SetupIntroView(icon: NSImage(named: NSImage.applicationIconName))
    private let choicesView = SetupChoicesView()
    private let lightGunsView = LightGunSetupPageView()
    private let readyText = SetupPanelView.body("")
    private lazy var panels = makePanels()

    init(
        config: AppConfig,
        fs: FileSystem,
        choices: SetupChoices,
        lightGuns: LightGunSetupController?,
        motion: Motion,
        presentSaveFailure: @escaping @MainActor (Error) -> Void = SetupAssistantWindowController.presentSaveFailureAlert,
        onComplete: @escaping @MainActor (AppConfig) -> Void
    ) {
        baseConfig = config
        self.fs = fs
        self.choices = choices
        self.lightGuns = lightGuns
        self.motion = motion
        self.presentSaveFailure = presentSaveFailure
        self.onComplete = onComplete

        // No close button: without setup there is nothing to go to.
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "OmniEmu Setup")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        buildContent(in: window)
        connect()
        show(motion.intro == nil ? .welcome : .intro, kind: .fade)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        guard step == .intro, let duration = motion.intro else { return }
        window?.makeFirstResponder(introView)
        if !motion.isReduced { introView.play(over: duration * 0.6) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            self?.endIntro()
        }
    }

    // MARK: - Screens

    private func buildContent(in window: NSWindow) {
        guard let content = window.contentView else { return }
        let backdrop = SetupBackdropView(isAnimated: !motion.isReduced)
        for view in [backdrop, stage] {
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        content.addSubview(downloads)
        NSLayoutConstraint.activate([
            downloads.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            downloads.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        stage.wantsLayer = true
        transition.timingFunction = CAMediaTimingFunction(name: .default)
        transition.duration = motion.isReduced ? 0.3 : 1
        stage.animations = ["subviews": transition]
    }

    private func makePanels() -> [SetupStep: SetupPanelView] {
        let panels: [SetupStep: SetupPanelView] = [
            .welcome: SetupPanelView(title: String(localized: "Welcome to OmniEmu!"), content: SetupPanelView.body(Self.welcomeText(offersLightGuns: lightGuns != nil)), hasBack: false),
            .emulators: SetupPanelView(title: String(localized: "Emulators and Cores"), content: makeEmulatorsContent()),
            .lightGuns: SetupPanelView(title: String(localized: "Light Guns"), content: lightGunsView),
            .ready: SetupPanelView(title: String(localized: "Let’s Go!"), content: readyText, next: String(localized: "Go"), tint: .green),
        ]
        for panel in panels.values {
            panel.onNext = { [weak self] in self?.goForward() }
            panel.onBack = { [weak self] in self?.goBack() }
        }
        return panels
    }

    private func makeEmulatorsContent() -> NSView {
        let content = NSStackView(views: [SetupPanelView.body(Self.emulatorsText), choicesView])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        NSLayoutConstraint.activate([
            choicesView.widthAnchor.constraint(equalTo: content.widthAnchor),
            choicesView.heightAnchor.constraint(equalToConstant: 194),
        ])
        return content
    }

    private func connect() {
        introView.onSkip = { [weak self] in self?.endIntro() }
        choicesView.onSelect = { [weak self] in self?.choices.select($0, $1) }
        choicesView.onLocate = { [weak self] in self?.locate($0) }
        choices.onChange = { [weak self] in self?.renderChoices() }
        renderChoices()
        guard let lightGuns else { return }
        lightGunsView.onEnabledChanged = { [weak lightGuns] in lightGuns?.setUserEnabled($0) }
        lightGunsView.onAction = { [weak lightGuns] in lightGuns?.perform($0) }
        lightGuns.onChange = { [weak self] in self?.render($0) }
        render(lightGuns.status)
    }

    private func renderChoices() {
        choicesView.show(choices.groups)
        downloads.show(choices.downloading)
        readyText.stringValue = Self.readyText(failed: choices.failed)
    }

    private func render(_ status: LightGunSetupStatus) {
        lightGunsView.render(status)
        panels[.lightGuns]?.nextButton.isEnabled = status.canFinish
    }

    private func show(_ step: SetupStep, kind: CATransitionType, from side: CATransitionSubtype? = nil) {
        self.step = step
        transition.type = motion.isReduced ? .fade : kind
        transition.subtype = motion.isReduced ? nil : side
        let screen = panels[step] ?? introView
        screen.frame = stage.bounds
        screen.autoresizingMask = [.width, .height]
        if let current = stage.subviews.first {
            stage.animator().replaceSubview(current, with: screen)
        } else {
            stage.addSubview(screen)
        }
        // Approvals in System Settings and guns being plugged in arrive
        // without notification: poll only while the screen is shown.
        if step == .lightGuns {
            lightGuns?.startMonitoring()
        } else {
            lightGuns?.stopMonitoring()
        }
    }

    // MARK: - Moving on

    /// The intro can end by itself, by a click, or both.
    private func endIntro() {
        if step == .intro { goForward() }
    }

    private func isShown(_ step: SetupStep) -> Bool { step != .lightGuns || lightGuns != nil }

    func goForward() {
        switch step {
        case .intro: break
        case .welcome: choices.refresh()
        case .emulators: choices.startDownloads()
        case .lightGuns: guard lightGuns?.status.canFinish != false else { return }
        case .ready: return finish()
        }
        guard let next = step.next(where: isShown) else { return }
        show(next, kind: step == .intro ? .fade : .push, from: step == .intro ? nil : .fromRight)
    }

    func goBack() {
        step.previous(where: isShown).map { show($0, kind: .push, from: .fromLeft) }
    }

    private func locate(_ id: SetupChoiceRow.ID) {
        guard case .emulator(let emulatorID) = id, let backend = EmulatorBackend.backend(id: emulatorID) else { return }
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose the \(backend.displayName) executable")
        panel.prompt = String(localized: "Use This \(backend.displayName)")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        choices.locate(emulatorID, executable: url.path)
    }

    /// Saves the choices and hands the config on. A failed save keeps the
    /// assistant open: completing anyway would silently discard the setup
    /// and show the assistant again on the next launch.
    private func finish() {
        // A gun plugged in since then has to be set up first.
        lightGuns?.refresh()
        guard lightGuns?.status.canFinish != false else { return show(.lightGuns, kind: .push, from: .fromLeft) }
        let updated = choices.apply(to: baseConfig, lightGunsEnabled: lightGuns?.status.enabled ?? false)
        do {
            try updated.save(fs: fs)
        } catch {
            NSLog("Setup assistant failed to save config: %@", error.localizedDescription)
            presentSaveFailure(error)
            return
        }
        // Finish first: closing the assistant while it is the only window
        // would terminate the app (last-window-closed policy) before the
        // main window exists.
        onComplete(updated)
        close()
    }

    static func presentSaveFailureAlert(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Could not save your setup")
        alert.informativeText = String(localized: "\(error.localizedDescription)\n\nFix the problem and click Go again.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }

    // MARK: - Wording

    private static func welcomeText(offersLightGuns: Bool) -> String {
        """
        An exciting world of video games is within your grasp. To help you get started, we’d like to ask you a few quick \
        questions which will guide you through the following…

        • Choose the emulators and cores your games run on.\(offersLightGuns ? "\n• Set up light guns, if you have any." : "")

        OmniEmu does not include games or BIOS files. The game folders of the emulators on this Mac are picked up by themselves.

        Click on the ‘Next’ button to begin!
        """
    }

    private static let emulatorsText = """
    OmniEmu plays games in the emulators on this Mac and, thanks to the work of great open source projects, in cores of \
    its own. What you tick is downloaded if it is missing. A select few require you to tick and confirm them.
    """

    static func readyText(failed: [String]) -> String {
        var paragraphs = [
            String(localized: "Great! You are all set up now and ready to get gaming!"),
            String(localized: "Remember you can change the controls for yourself and other players, the emulators and the game folders via the Preferences at any time."),
        ]
        if !failed.isEmpty {
            paragraphs.append(
                String(localized: "Could not download: \(failed.joined(separator: ", ")). Go back and click ‘Next’ to try again, or do it later in Preferences → Platforms.")
            )
        }
        paragraphs.append(String(localized: "Click the ‘Go’ button to begin your adventure."))
        return paragraphs.joined(separator: "\n\n")
    }
}

extension SetupAssistantWindowController: NSWindowDelegate {
    /// Back from installing an emulator, perhaps.
    func windowDidBecomeKey(_ notification: Notification) {
        if step == .emulators { choices.refresh() }
    }
}
