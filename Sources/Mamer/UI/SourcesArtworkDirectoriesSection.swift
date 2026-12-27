import AppKit

/// The artwork directory table of the Game Sources tab with its
/// Add/Remove buttons, listing the selected emulator's directories and
/// editing their paths in place. The tab lays the controls out.
@MainActor
final class SourcesArtworkDirectoriesSection: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    let addButton = NSButton()
    let removeButton = NSButton()
    /// Asks the user for directories, starting at the given path.
    var chooseDirectories: ((_ message: String, _ startingAt: String?) -> [URL])?
    /// Runs after the directories changed.
    var onEdit: (() -> Void)?

    private let draft: SourcesEmulatorDraft

    init(draft: SourcesEmulatorDraft) {
        self.draft = draft
        super.init()
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let column = PrefsLayout.makeEditableColumn(identifier: "path", title: "Path", width: 420)
        table.addTableColumn(column)
        table.target = self
        table.doubleAction = #selector(beginEditingCell(_:))
        PrefsLayout.configureButton(addButton, title: "Add Directory…", target: self, action: #selector(addDirectory(_:)))
        PrefsLayout.configureButton(removeButton, title: "Remove", target: self, action: #selector(removeDirectory(_:)))
    }

    /// Controls the tab enables only while an emulator is selected.
    var controls: [NSControl] { [table, addButton, removeButton] }

    func reload() {
        table.reloadData()
    }

    /// Remove is available only for a selected, existing row.
    func updateButtonStates() {
        let row = table.selectedRow
        removeButton.isEnabled = draft.selectedIndex != nil
            && row >= 0
            && row < draft.artworkDirectories.count
    }

    // MARK: - Actions

    @objc private func addDirectory(_ sender: NSButton) {
        guard draft.selectedIndex != nil else { return }
        table.commitCellEdit()
        let start = draft.artworkDirectories.last
        let urls = chooseDirectories?("Choose artwork directories", start) ?? []
        guard let lastRow = draft.addArtworkDirectories(urls.map(\.path)) else { return }
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: lastRow), byExtendingSelection: false)
        onEdit?()
        updateButtonStates()
    }

    @objc private func removeDirectory(_ sender: NSButton) {
        table.commitCellEdit()
        guard table.selectedRow >= 0, draft.removeArtworkDirectory(at: table.selectedRow) else { return }
        table.reloadData()
        onEdit?()
        updateButtonStates()
    }

    @objc private func beginEditingCell(_ sender: Any?) {
        table.editClickedCell()
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        draft.artworkDirectories.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        draft.artworkValue(row: row)
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        if draft.setArtworkPath(object as? String, at: row) { onEdit?() }
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtonStates()
    }
}
