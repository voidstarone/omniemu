import AppKit

/// The emulator table of the Game Sources tab: its columns, data source
/// and selection. The tab lays the table out and reacts to selection.
@MainActor
final class SourcesEmulatorListSection: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    /// Runs after the selected emulator changed (or was cleared).
    var onSelectionChanged: (() -> Void)?

    private let draft: SourcesEmulatorDraft

    init(draft: SourcesEmulatorDraft) {
        self.draft = draft
        super.init()
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.addTableColumn(PrefsLayout.makeColumn(identifier: SourcesEmulatorDraft.EmulatorColumn.name.rawValue, title: "Name", width: 105))
        table.addTableColumn(PrefsLayout.makeColumn(identifier: SourcesEmulatorDraft.EmulatorColumn.backend.rawValue, title: "Backend", width: 70))
        table.addTableColumn(PrefsLayout.makeColumn(identifier: SourcesEmulatorDraft.EmulatorColumn.executable.rawValue, title: "Executable", width: 125))
        table.addTableColumn(PrefsLayout.makeColumn(identifier: SourcesEmulatorDraft.EmulatorColumn.media.rawValue, title: "Media", width: 45))
    }

    /// Reloads every row and selects `index` (the first row when it does
    /// not exist, nothing for an empty list).
    func reload(selecting index: Int?) {
        table.reloadData()
        let selection = draft.selectionAfterReload(requesting: index)
        draft.select(selection)
        if let selection {
            table.selectRowIndexes(IndexSet(integer: selection), byExtendingSelection: false)
        }
    }

    /// Redraws the selected row after one of its values changed.
    func reloadSelectedRow() {
        guard let index = draft.selectedIndex else { return }
        table.reloadData(
            forRowIndexes: IndexSet(integer: index),
            columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns)
        )
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        draft.emulators.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        draft.emulatorValue(row: row, column: tableColumn?.identifier.rawValue ?? "")
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        false
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        draft.select(table.selectedRow)
        onSelectionChanged?()
    }
}
