import AppKit

/// The window controller's concerns the Directories tab delegates upward.
@MainActor
protocol DirectoriesTabViewDelegate: AnyObject {
    func directoriesTabChanged()
    func directoriesTabSyncMedia()
}

/// Directories tab: support/cache locations, copies of games on network
/// drives, library cache sync button and the path summary. Owns its fields and validation-free editing; the
/// window controller reads the expanded paths back when saving.
@MainActor
final class DirectoriesTabView: NSView, NSTextFieldDelegate {
    weak var delegate: DirectoriesTabViewDelegate?

    private let supportDirectoryField = NSTextField()
    private let cacheDirectoryField = NSTextField()
    let copyAllCheckbox = NSButton(
        checkboxWithTitle: String(localized: "Copy every game on a network drive to this Mac to play it"), target: nil, action: nil
    )
    let retentionPopup = NSPopUpButton()
    private let configPathSummaryLabel = NSTextField(wrappingLabelWithString: "")
    private let syncMediaStatusLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        PrefsLayout.configureField(supportDirectoryField, delegate: self)
        PrefsLayout.configureField(cacheDirectoryField, delegate: self)

        let supportBrowse = NSButton(title: String(localized: "Browse…"), target: self, action: #selector(browseSupportDirectory(_:)))
        supportBrowse.bezelStyle = .rounded
        supportBrowse.translatesAutoresizingMaskIntoConstraints = false
        let cacheBrowse = NSButton(title: String(localized: "Browse…"), target: self, action: #selector(browseCacheDirectory(_:)))
        cacheBrowse.bezelStyle = .rounded
        cacheBrowse.translatesAutoresizingMaskIntoConstraints = false

        configPathSummaryLabel.font = .systemFont(ofSize: 11)
        configPathSummaryLabel.textColor = .secondaryLabelColor
        configPathSummaryLabel.isSelectable = true
        configPathSummaryLabel.translatesAutoresizingMaskIntoConstraints = false

        let note = NSTextField(wrappingLabelWithString: String(localized: "OmniEmu writes config.plist and favorites.json to the support directory. Library scans are cached in the cache directory, and downloaded thumbnails land in the support directory's artwork folder. Each console has a folder of its own there: games you drag in go to its games folder, BIOS files to its support folder. Changing a directory switches to what the new one holds; nothing is moved or deleted."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false

        copyAllCheckbox.target = self
        copyAllCheckbox.action = #selector(localGamesChanged(_:))
        for retention in LocalGameRetention.allCases {
            retentionPopup.addItem(withTitle: retention.title)
            retentionPopup.lastItem?.representedObject = retention.rawValue
        }
        retentionPopup.target = self
        retentionPopup.action = #selector(localGamesChanged(_:))
        retentionPopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let retentionRow = NSStackView(views: [NSTextField(labelWithString: String(localized: "Keep copies:")), retentionPopup])
        retentionRow.spacing = 8

        let syncMediaButton = NSButton(title: String(localized: "Sync Media Now"), target: self, action: #selector(syncMediaClicked(_:)))
        syncMediaButton.bezelStyle = .rounded
        syncMediaButton.translatesAutoresizingMaskIntoConstraints = false

        syncMediaStatusLabel.font = .systemFont(ofSize: 11)
        syncMediaStatusLabel.textColor = .secondaryLabelColor
        syncMediaStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        let syncNote = NSTextField(wrappingLabelWithString: String(localized: "Rescans the platforms' game folders and stores the result in the library database (library.sqlite); launch shows the stored library without scanning. Run this (or Library > Rescan Library) after adding or removing game files."))
        syncNote.font = .systemFont(ofSize: 11)
        syncNote.textColor = .secondaryLabelColor
        syncNote.translatesAutoresizingMaskIntoConstraints = false

        let syncRow = NSStackView(views: [syncMediaButton, syncMediaStatusLabel])
        syncRow.orientation = .horizontal
        syncRow.alignment = .centerY
        syncRow.spacing = 8
        syncRow.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Storage locations")), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow(String(localized: "Support directory"), controls: [supportDirectoryField, supportBrowse]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow(String(localized: "Cache directory"), controls: [cacheDirectoryField, cacheBrowse]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Games on network drives")), to: stack)
        stack.addArrangedSubview(copyAllCheckbox)
        stack.addArrangedSubview(retentionRow)
        PrefsLayout.addFullWidth(PrefsLayout.hintLabel(
            String(localized: "Platforms can copy only their own games instead, and Get Info changes this for a single game. When space is needed, the copies played longest ago are deleted first. Games already on this Mac are not copied.")
        ), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Library cache")), to: stack)
        PrefsLayout.addFullWidth(syncRow, to: stack)
        PrefsLayout.addFullWidth(syncNote, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Where files land")), to: stack)
        PrefsLayout.addFullWidth(configPathSummaryLabel, to: stack)
        PrefsLayout.addFullWidth(note, to: stack)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
        ])
        updateDirectorySummary()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - Loading

    func load(config: AppConfig) {
        supportDirectoryField.stringValue = config.paths.supportDirectory.path
        cacheDirectoryField.stringValue = config.paths.cacheDirectory.path
        copyAllCheckbox.state = config.localGames.copiesAll ? .on : .off
        retentionPopup.selectItem(at: retentionPopup.indexOfItem(withRepresentedObject: config.localGames.retention.rawValue))
        updateDirectorySummary()
    }

    /// Expanded support path for config building.
    var supportPath: String {
        PreferencesModel.expandPath(
            supportDirectoryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// Expanded cache path for config building.
    var cachePath: String {
        PreferencesModel.expandPath(
            cacheDirectoryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// Both paths, expanded, for config building.
    var draft: DirectoriesDraft {
        DirectoriesDraft(supportPath: supportPath, cachePath: cachePath, localGames: localGames)
    }

    private var localGames: LocalGameSettings {
        LocalGameSettings(
            copiesAll: copyAllCheckbox.state == .on,
            retention: (retentionPopup.selectedItem?.representedObject as? String).flatMap(LocalGameRetention.init) ?? .untilQuit
        )
    }

    private func updateDirectorySummary() {
        let supportPath = supportPath
        let supportURL = supportPath.isEmpty ? nil : URL(fileURLWithPath: supportPath, isDirectory: true)

        let configPath = supportURL?.appendingPathComponent("config.plist").path ?? String(localized: "(support directory not set)")
        let libraryFile = supportURL.map {
            AppPaths(supportDirectory: $0, cacheDirectory: URL(fileURLWithPath: cachePath, isDirectory: true)).libraryDatabase.path
        } ?? String(localized: "(support directory not set)")
        let artworkPath = supportURL?.appendingPathComponent("artwork", isDirectory: true).path ?? String(localized: "(support directory not set)")
        configPathSummaryLabel.stringValue = [
            "config.plist: \(configPath)",
            String(localized: "Library database: \(libraryFile)"),
            String(localized: "Downloaded artwork: \(artworkPath)/<backend>/"),
        ].joined(separator: "\n")
    }

    // MARK: - Actions

    @objc private func localGamesChanged(_ sender: NSControl) {
        delegate?.directoriesTabChanged()
    }

    @objc private func browseSupportDirectory(_ sender: NSButton) {
        browseDirectory(into: supportDirectoryField, message: String(localized: "Choose the support directory"))
    }

    @objc private func browseCacheDirectory(_ sender: NSButton) {
        browseDirectory(into: cacheDirectoryField, message: String(localized: "Choose the cache directory"))
    }

    private func browseDirectory(into field: NSTextField, message: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        panel.message = message
        let current = PreferencesModel.expandPath(field.stringValue)
        if !current.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: current, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        field.stringValue = url.path
        updateDirectorySummary()
        delegate?.directoriesTabChanged()
    }

    @objc private func syncMediaClicked(_ sender: NSButton) {
        syncMediaStatusLabel.stringValue = String(localized: "Scanning…")
        delegate?.directoriesTabSyncMedia()
        syncMediaStatusLabel.stringValue = String(localized: "Scan started; the library refreshes when it finishes.")
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              field === supportDirectoryField || field === cacheDirectoryField else { return }
        updateDirectorySummary()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              field === supportDirectoryField || field === cacheDirectoryField else { return }
        let expanded = PreferencesModel.expandPath(field.stringValue)
        if !expanded.isEmpty, expanded != field.stringValue {
            field.stringValue = expanded
        }
        updateDirectorySummary()
        delegate?.directoriesTabChanged()
    }
}
