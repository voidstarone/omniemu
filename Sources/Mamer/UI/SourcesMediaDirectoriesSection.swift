import AppKit

/// The media directory table of the Game Sources tab with its Add/Remove
/// buttons: lists the selected emulator's directories and edits the Group
/// hint in place. The tab lays the controls out.
@MainActor
final class SourcesMediaDirectoriesSection: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    let addButton = NSButton()
    let removeButton = NSButton()
    /// Asks the user for directories, starting at the given path.
    var chooseDirectories: ((_ message: String, _ startingAt: String?) -> [URL])?
    /// Runs after the directories or a group hint changed.
    var onEdit: (() -> Void)?

    private let draft: SourcesEmulatorDraft

    init(draft: SourcesEmulatorDraft) {
        self.draft = draft
        super.init()
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.target = self
        table.doubleAction = #selector(beginEditingGroup(_:))
        let pathColumn = PrefsLayout.makeColumn(identifier: SourcesEmulatorDraft.MediaColumn.path.rawValue, title: "Path", width: 360)
        pathColumn.isEditable = false
        let groupColumn = PrefsLayout.makeColumn(identifier: SourcesEmulatorDraft.MediaColumn.group.rawValue, title: "Group", width: 110)
        groupColumn.isEditable = true
        table.addTableColumn(pathColumn)
        table.addTableColumn(groupColumn)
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
            && row < draft.mediaDirectories.count
    }

    // MARK: - Actions

    @objc private func addDirectory(_ sender: NSButton) {
        guard draft.selectedIndex != nil else { return }
        let start = draft.mediaDirectories.last?.path
        let urls = chooseDirectories?("Choose media directories", start) ?? []
        guard let lastRow = draft.addMediaDirectories(urls.map(\.path)) else { return }
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: lastRow), byExtendingSelection: false)
        onEdit?()
        updateButtonStates()
    }

    @objc private func removeDirectory(_ sender: NSButton) {
        guard table.selectedRow >= 0, draft.removeMediaDirectory(at: table.selectedRow) else { return }
        table.reloadData()
        onEdit?()
        updateButtonStates()
    }

    /// Double-clicking a media row starts editing the Group hint cell.
    @objc private func beginEditingGroup(_ sender: Any?) {
        guard table.selectedRow >= 0,
              let groupColumn = table.tableColumns.firstIndex(where: {
                  $0.identifier.rawValue == SourcesEmulatorDraft.MediaColumn.group.rawValue
              }) else {
            return
        }
        table.editColumn(groupColumn, row: table.selectedRow, with: nil, select: true)
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        draft.mediaDirectories.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        draft.mediaValue(row: row, column: tableColumn?.identifier.rawValue ?? "")
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard tableColumn?.identifier.rawValue == SourcesEmulatorDraft.MediaColumn.group.rawValue,
              draft.setMediaGroup(object as? String, at: row) else { return }
        onEdit?()
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        tableColumn?.identifier.rawValue == SourcesEmulatorDraft.MediaColumn.group.rawValue
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtonStates()
    }
}
