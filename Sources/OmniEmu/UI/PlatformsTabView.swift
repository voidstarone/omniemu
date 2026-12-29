import AppKit

/// The window controller's concerns the Platforms tab delegates upward:
/// open panels and applying the edits stay with the coordinator.
@MainActor
protocol PlatformsTabViewDelegate: AnyObject {
    func platformsTabChanged()
    func platformsTabChooseExecutable(initialPath: String) -> String?
    func platformsTabChooseDirectories(message: String, startingAt path: String?) -> [URL]
    /// Files, or folders with files.
    func platformsTabChooseBIOS(message: String) -> [URL]
    func platformsTabConfirmEmptied(platform: String, defaultFolder: String) -> EmptiedFoldersChoice
}

/// Platforms tab: the platforms on the left; for the selected one, a Games
/// tab with its folders and an Emulator tab with what runs them. The draft
/// is read back by the window controller when building the saved config.
@MainActor
final class PlatformsTabView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    weak var delegate: PlatformsTabViewDelegate?

    let draft: PlatformsDraft
    let table = NSTableView()
    private(set) lazy var gamesView = PlatformGamesView(draft: draft) { [weak self] in self?.edited() }
    private(set) lazy var emulatorView = PlatformEmulatorView(draft: draft) { [weak self] in self?.edited() }
    let detailTabs = NSTabView()

    /// Runs the Scan Games button; nil (first setup) hides it.
    var scanner: PlatformScanning? {
        didSet {
            scanner?.observeScans { [weak self] in self?.scanChanged() }
            reloadScan()
        }
    }

    /// Downloads cores for the built-in player; nil (first setup) hides that.
    var cores: PlatformCoreInstalling? {
        didSet { emulatorView.cores = cores }
    }

    /// Takes in the BIOS files those cores need.
    var bios: PlatformBIOSInstalling? {
        didSet { emulatorView.bios = bios }
    }

    /// Sets up emulators OmniEmu can have a copy of its own of.
    var installers: EmulatorInstallerCatalog? {
        didSet { emulatorView.installers = installers }
    }

    /// What the consoles are called.
    var consoleNames: ConsoleNames {
        get { draft.consoleNames }
        set {
            guard newValue != draft.consoleNames else { return }
            draft.consoleNames = newValue
            reloadAll()
        }
    }

    private let platformTitle = NSTextField(labelWithString: "")
    let scanButton = NSButton()
    let scanStatus = NSTextField(labelWithString: "")
    private let addButton = NSButton()
    private let removeButton = NSButton()

    /// `application` is the running OmniEmu.app.
    init(application: URL, consoleNames: ConsoleNames = .standard) {
        draft = PlatformsDraft(application: application, consoleNames: consoleNames)
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        wire()
        layOut()
        reloadDetail()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows a config's platforms (window show), keeping the
    /// selected one when it is still there.
    func load(config: AppConfig) {
        draft.load(platforms: config.platforms, emulators: config.emulators, picks: config.consoleEmulators, storage: config.storage)
        reloadAll()
    }

    /// Brings up what runs a platform's games.
    func showEmulator(of consoleKey: String) {
        commitDetailEdits()
        guard let row = draft.platforms.firstIndex(where: { $0.key == consoleKey }) else { return }
        draft.select(row: row)
        reloadAll()
        detailTabs.selectTabViewItem(withIdentifier: "emulator")
    }

    /// Takes over the edits as they were stored (paths expanded) without
    /// disturbing what is on screen.
    func stored(config: AppConfig) {
        let movedStorage = config.storage != draft.storage
        draft.load(platforms: config.platforms, emulators: config.emulators, picks: config.consoleEmulators, storage: config.storage)
        if movedStorage { gamesView.reloadFolders() }
        reloadScan()
    }

    // MARK: - Layout

    private func wire() {
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel(String(localized: "Platforms"))
        for (column, title, width) in [
            (PlatformsDraft.Column.platform, String(localized: "Platform"), 125),
            (.emulator, String(localized: "Emulator"), 105),
            (.folders, String(localized: "Folders"), 50),
        ] {
            table.addTableColumn(PrefsLayout.makeColumn(identifier: column.rawValue, title: title, width: CGFloat(width)))
        }
        PrefsLayout.configureButton(addButton, title: String(localized: "Add…"), target: self, action: #selector(addPlatform(_:)))
        PrefsLayout.configureButton(removeButton, title: String(localized: "Remove"), target: self, action: #selector(removePlatform(_:)))

        PrefsLayout.configureButton(scanButton, title: String(localized: "Scan Games"), target: self, action: #selector(scanGames(_:)))
        scanStatus.font = .systemFont(ofSize: 11)
        scanStatus.textColor = .secondaryLabelColor
        scanStatus.alignment = .right
        scanStatus.lineBreakMode = .byTruncatingTail
        scanStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let chooseDirectories: (String, String?) -> [URL] = { [weak self] message, path in
            self?.delegate?.platformsTabChooseDirectories(message: message, startingAt: path) ?? []
        }
        for section in [gamesView.games, emulatorView.ownFolders] {
            section.chooseDirectories = chooseDirectories
        }
        gamesView.confirmEmptied = { [weak self] platform, folder in
            self?.delegate?.platformsTabConfirmEmptied(platform: platform, defaultFolder: folder) ?? .leaveEmpty
        }
        emulatorView.chooseBIOS = { [weak self] message in
            self?.delegate?.platformsTabChooseBIOS(message: message) ?? []
        }
        emulatorView.chooseExecutable = { [weak self] path in
            self?.delegate?.platformsTabChooseExecutable(initialPath: path)
        }
    }

    private func layOut() {
        let left = PrefsLayout.column()
        let scroll = PrefsLayout.makeScrollView(for: table)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        PrefsLayout.addFullWidth(scroll, to: left)
        left.addArrangedSubview(PrefsLayout.buttonRow([addButton, removeButton]))

        platformTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        platformTitle.translatesAutoresizingMaskIntoConstraints = false
        detailTabs.translatesAutoresizingMaskIntoConstraints = false
        // See PreferencesWindowController: item views are laid out when added.
        detailTabs.frame = NSRect(x: 0, y: 0, width: 560, height: 440)
        for (id, label, view) in [
            ("games", String(localized: "Games"), gamesView as NSView),
            ("emulator", String(localized: "Emulator"), emulatorView),
        ] {
            let item = NSTabViewItem(identifier: id)
            item.label = label
            item.view = VerticalScrollContainer(content: view)
            detailTabs.addTabViewItem(item)
        }

        addSubview(left)
        addSubview(platformTitle)
        for view in [scanButton, scanStatus] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        addSubview(detailTabs)
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            left.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            left.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            left.widthAnchor.constraint(equalToConstant: 310),

            platformTitle.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            platformTitle.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 18),

            scanButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            scanButton.centerYAnchor.constraint(equalTo: platformTitle.centerYAnchor),
            scanStatus.trailingAnchor.constraint(equalTo: scanButton.leadingAnchor, constant: -8),
            scanStatus.centerYAnchor.constraint(equalTo: platformTitle.centerYAnchor),
            scanStatus.leadingAnchor.constraint(greaterThanOrEqualTo: platformTitle.trailingAnchor, constant: 12),

            detailTabs.topAnchor.constraint(equalTo: platformTitle.bottomAnchor, constant: 8),
            detailTabs.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 16),
            detailTabs.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            detailTabs.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
    }

    // MARK: - Showing the draft

    private func reloadAll() {
        table.reloadData()
        if let row = draft.selectedIndex {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        reloadDetail()
    }

    private func reloadDetail() {
        platformTitle.stringValue = draft.selectedPlatform.map(draft.title(of:)) ?? String(localized: "No platform selected")
        removeButton.isEnabled = draft.selectedPlatform != nil
        gamesView.reload(enabled: draft.selectedPlatform != nil)
        emulatorView.reload()
        reloadScan()
    }

    /// A scan may have found the BIOS a core lacked.
    private func scanChanged() {
        reloadScan()
        emulatorView.reloadGuide()
    }

    private func reloadScan() {
        let state = draft.selectedPlatform.flatMap { scanner?.state(of: $0.key) }
        scanButton.isHidden = state == nil
        scanStatus.isHidden = state == nil
        scanButton.isEnabled = state?.canScan == true
        scanStatus.stringValue = state?.text ?? ""
        scanStatus.toolTip = state?.text
    }

    /// An emulator's name or a pick can show in any row.
    private func edited() {
        table.reloadData(
            forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows),
            columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns)
        )
        reloadScan()
        delegate?.platformsTabChanged()
    }

    // MARK: - Actions

    /// Edits still in a text field are applied before scanning.
    @objc private func scanGames(_ sender: NSButton) {
        commitDetailEdits()
        guard let key = draft.selectedPlatform?.key,
              scanner?.state(of: key).canScan == true else { return }
        scanner?.scan(consoleKey: key)
    }

    /// Stores an edit in progress in the detail pane while the platform it
    /// belongs to is still selected.
    private func commitDetailEdits() {
        guard let editor = window?.firstResponder as? NSText,
              let view = editor.delegate as? NSView, view.isDescendant(of: detailTabs) else { return }
        window?.makeFirstResponder(table)
    }

    @objc private func addPlatform(_ sender: NSButton) {
        commitDetailEdits()
        // The pop-up holds its target weakly: the sheet must outlive the dialog.
        let sheet = AddPlatformSheet(consoles: draft.addableConsoles) { [cores] in cores?.coreName(for: $0) }
        guard let choice = withExtendedLifetime(sheet, { sheet.runModal() }) else { return }
        add(choice)
    }

    /// The core downloads once the platform is stored.
    func add(_ choice: AddPlatformSheet.Choice) {
        guard draft.addPlatform(choice.name) else { return }
        if let wantsCore = choice.wantsCore { draft.pickBuiltInPlayer(wantsCore) }
        reloadAll()
        delegate?.platformsTabChanged()
        guard choice.wantsCore == true, let key = draft.selectedKey else { return }
        cores?.install(consoleKey: key)
        askForBIOS(of: key)
    }

    /// Shows where to drag a BIOS that is still missing, after a look for
    /// one the user has already.
    private func askForBIOS(of consoleKey: String) {
        guard let bios, bios.bios(for: consoleKey)?.isReady == false else { return }
        detailTabs.selectTabViewItem(withIdentifier: "emulator")
        bios.searchOnce(consoleKey: consoleKey, gameFolders: draft.gameDirectories)
    }

    @objc private func removePlatform(_ sender: NSButton) {
        commitDetailEdits()
        guard draft.removeSelectedPlatform() else { return }
        reloadAll()
        delegate?.platformsTabChanged()
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        draft.platforms.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        draft.value(row: row, column: tableColumn?.identifier.rawValue ?? "")
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        false
    }

    func selectionShouldChange(in tableView: NSTableView) -> Bool {
        commitDetailEdits()
        return true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        draft.select(row: table.selectedRow)
        reloadDetail()
    }
}
