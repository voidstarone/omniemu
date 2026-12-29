import AppKit

/// A platform's Emulator tab: which emulator runs its games, and that
/// emulator's settings. Offers whatever the draft lists, so a new emulator
/// shows up here without touching this view.
@MainActor
final class PlatformEmulatorView: NSView, NSTextFieldDelegate {
    /// Runs after a setting changed; for text, once its field is left.
    var onEdit: (() -> Void)?
    /// Presents the executable open panel.
    var chooseExecutable: ((_ initialPath: String) -> String?)?

    /// Downloads cores for the built-in player.
    var cores: PlatformCoreInstalling? {
        didSet {
            cores?.observeCores { [weak self] in self?.reloadGuide() }
            reloadGuide()
        }
    }
    /// Takes in the BIOS files those cores need.
    var bios: PlatformBIOSInstalling? {
        didSet {
            bios?.observeBIOS { [weak self] in self?.reloadGuide() }
            reloadGuide()
        }
    }
    /// Presents the open panel for BIOS files.
    var chooseBIOS: ((_ message: String) -> [URL])?

    /// Sets up emulators OmniEmu can have a copy of its own of.
    var installers: EmulatorInstallerCatalog? {
        didSet {
            installers?.all.forEach { $0.addObserver { [weak self] in self?.reloadInstallOffer() } }
            reloadInstallOffer()
        }
    }

    let installView = EmulatorInstallView()
    let playerGuide = PlatformPlayerGuideView()
    let emulatorPopUp = NSPopUpButton()
    let ownFolders: FolderListSection

    private let draft: PlatformsDraft
    private let explanation = PrefsLayout.hintLabel("")
    private let settings = PrefsLayout.column()
    private let settingsTitle = PrefsLayout.sectionLabel("")
    private let sharedHint = PrefsLayout.hintLabel("")
    private let browseButton = NSButton()
    let bundledHint = PrefsLayout.hintLabel(String(localized: "Included with OmniEmu; there is nothing to install or locate."))
    private(set) lazy var executableRow = row(String(localized: "Executable"), .executable, browseButton)
    private(set) lazy var argumentRows = [
        row(String(localized: "Extra args"), .extraArgs),
        row(String(localized: "Light gun args"), .lightgunArgs),
    ]
    private let removeButton = NSButton()
    private let fields: [EmulatorDetailField: NSTextField] = Dictionary(
        uniqueKeysWithValues: EmulatorDetailField.allCases.map { ($0, NSTextField()) }
    )

    init(draft: PlatformsDraft, onEdit: @escaping () -> Void) {
        self.draft = draft
        self.onEdit = onEdit
        ownFolders = FolderListSection(
            title: "", height: 72,
            paths: { draft.ownDirectories },
            store: { draft.ownDirectories = $0; onEdit() }
        )
        super.init(frame: .zero)
        emulatorPopUp.target = self
        emulatorPopUp.action = #selector(emulatorPicked(_:))
        emulatorPopUp.setAccessibilityLabel(String(localized: "Emulator"))
        PrefsLayout.configureButton(browseButton, title: String(localized: "Browse…"), target: self, action: #selector(browseExecutable(_:)))
        PrefsLayout.configureButton(removeButton, title: String(localized: "Remove Emulator"), target: self, action: #selector(removeEmulator(_:)))
        removeButton.toolTip = String(localized: "Removes this emulator from OmniEmu. The app itself stays installed.")
        playerGuide.onDrop = { [weak self] files in
            guard let self, let key = self.draft.selectedKey else { return }
            bios?.add(files, consoleKey: key)
        }
        playerGuide.onAction = { [weak self] in self?.perform($0) }
        installView.onInstall = { [weak self] in self?.currentInstaller?.install() }
        layOut()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func field(_ kind: EmulatorDetailField) -> NSTextField {
        fields[kind, default: NSTextField()]
    }

    private func layOut() {
        let placeholders: [EmulatorDetailField: String] = [
            .executable: "/path/to/emulator",
            .extraArgs: "-fullscreen",
            .lightgunArgs: "-lightgun",
        ]
        for (kind, field) in fields {
            PrefsLayout.configureField(field, placeholder: placeholders[kind] ?? "", delegate: self)
            field.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
        }
        PrefsLayout.addFullWidth(settingsTitle, to: settings)
        PrefsLayout.addFullWidth(bundledHint, to: settings)
        PrefsLayout.addFullWidth(sharedHint, to: settings)
        PrefsLayout.addFullWidth(row(String(localized: "Name"), .displayName), to: settings)
        PrefsLayout.addFullWidth(executableRow, to: settings)
        PrefsLayout.addFullWidth(installView, to: settings)
        argumentRows.forEach { PrefsLayout.addFullWidth($0, to: settings) }
        PrefsLayout.addFullWidth(ownFolders, to: settings)
        settings.addArrangedSubview(removeButton)

        let stack = PrefsLayout.column(spacing: 12)
        emulatorPopUp.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        stack.addArrangedSubview(PrefsLayout.labeledRow(String(localized: "Run games with"), controls: [emulatorPopUp], labelWidth: 100))
        PrefsLayout.addFullWidth(explanation, to: stack)
        PrefsLayout.addFullWidth(playerGuide, to: stack)
        PrefsLayout.addFullWidth(settings, to: stack)
        PrefsLayout.pin(stack, to: self, inset: 12)
    }

    private func row(_ title: String, _ kind: EmulatorDetailField, _ extra: NSView...) -> NSView {
        field(kind).setAccessibilityLabel(title)
        return PrefsLayout.labeledRow(title, controls: [field(kind)] + extra, labelWidth: 100)
    }

    // MARK: - Showing the draft

    func reload() {
        reloadPopUp()
        explanation.stringValue = draft.emulatorExplanation
        reloadGuide()
        reloadInstallOffer()
        let emulator = draft.currentEmulator
        settings.isHidden = emulator == nil
        guard let emulator else { return }

        settingsTitle.stringValue = String(localized: "\(emulator.displayName) settings")
        let platforms = draft.platformsOfCurrentEmulator
        sharedHint.stringValue = String(localized: "These apply to every platform it runs: \(platforms.joined(separator: ", ")).")
        sharedHint.isHidden = platforms.count < 2
        for (kind, field) in fields {
            field.stringValue = kind.text(for: emulator)
        }
        let isBundled = draft.currentBackend?.bundledExecutable != nil
        executableRow.isHidden = isBundled
        bundledHint.isHidden = !isBundled
        let takesArguments = draft.currentBackend?.takesExtraArguments ?? true
        argumentRows.forEach { $0.isHidden = !takesArguments }
        if case .listed(let title, let hint) = draft.currentBackend?.ownFolders {
            ownFolders.describe(title: title, hint: hint)
            ownFolders.isHidden = false
        } else {
            ownFolders.isHidden = true
        }
        ownFolders.reload()
    }

    private var currentInstaller: EmulatorInstaller? {
        draft.currentEmulator.flatMap { installers?.installer(for: $0.id) }
    }

    private func reloadInstallOffer() {
        installView.show(currentInstaller.map {
            EmulatorInstallOffer($0, executableInUse: draft.currentEmulator?.executable)
        })
    }

    func reloadGuide() {
        guard let platform = draft.selectedPlatform, let core = cores?.core(for: platform.key) else {
            playerGuide.show(nil)
            return
        }
        let bios = bios?.bios(for: platform.key)
        playerGuide.show(PlatformPlayerGuide(
            platform: draft.title(of: platform),
            core: core,
            bios: bios,
            isInUse: draft.currentEmulator?.id == BackendID.libretro
        ))
        // The BIOS is the step after the core; often it is here already.
        if core.state == .installed, let bios, !bios.isReady {
            self.bios?.searchOnce(consoleKey: platform.key, gameFolders: draft.gameDirectories)
        }
    }

    private func reloadPopUp() {
        emulatorPopUp.removeAllItems()
        emulatorPopUp.isEnabled = draft.selectedKey != nil
        guard draft.selectedKey != nil else { return }
        addItem(draft.automaticEmulator.map { String(localized: "Automatic (\($0.displayName))") } ?? String(localized: "Choose an emulator…"), id: nil)
        emulatorPopUp.menu?.addItem(.separator())
        for option in draft.emulatorOptions {
            addItem(option.isSetUp ? option.displayName : String(localized: "\(option.displayName) (not set up)"), id: option.id)
        }
        let index = draft.currentPick.map { emulatorPopUp.indexOfItem(withRepresentedObject: $0) } ?? 0
        emulatorPopUp.selectItem(at: max(index, 0))
    }

    /// Added to the menu directly: addItem(withTitle:) drops an earlier
    /// item of the same name.
    private func addItem(_ title: String, id: String?) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.representedObject = id
        emulatorPopUp.menu?.addItem(item)
    }

    // MARK: - Actions

    @objc private func emulatorPicked(_ sender: NSPopUpButton) {
        pick(sender.selectedItem?.representedObject as? String)
    }

    private func pick(_ id: String?) {
        draft.pickEmulator(id)
        reload()
        onEdit?()
    }

    private func perform(_ action: PlatformPlayerGuide.Action) {
        guard let platform = draft.selectedPlatform else { return }
        switch action {
        case .downloadCore:
            cores?.install(consoleKey: platform.key)
        case .searchBIOS:
            bios?.search(consoleKey: platform.key, gameFolders: draft.gameDirectories)
        case .chooseBIOS:
            let message = String(localized: "Choose your \(draft.title(of: platform)) BIOS file, or the folder it is in")
            bios?.add(chooseBIOS?(message) ?? [], consoleKey: platform.key)
        case .usePlayer:
            pick(BackendID.libretro)
        }
    }

    @objc private func browseExecutable(_ sender: NSButton) {
        guard let path = chooseExecutable?(field(.executable).stringValue) else { return }
        draft.updateCurrentEmulator { $0.executable = path }
        reload()
        onEdit?()
    }

    @objc private func removeEmulator(_ sender: NSButton) {
        draft.removeCurrentEmulator()
        reload()
        onEdit?()
    }

    // MARK: - NSTextFieldDelegate

    private func kind(of notification: Notification) -> (NSTextField, EmulatorDetailField)? {
        guard let field = notification.object as? NSTextField,
              let kind = field.identifier.flatMap({ EmulatorDetailField(rawValue: $0.rawValue) }) else { return nil }
        return (field, kind)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let (field, kind) = kind(of: notification) else { return }
        draft.updateCurrentEmulator { kind.apply(field.stringValue, to: &$0) }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let (field, kind) = kind(of: notification) else { return }
        if let committed = kind.committedText(for: field.stringValue) {
            field.stringValue = committed
            draft.updateCurrentEmulator { kind.apply(committed, to: &$0) }
        }
        onEdit?()
        // The new name shows in the menu and titles too.
        if kind == .displayName { reload() }
    }
}
