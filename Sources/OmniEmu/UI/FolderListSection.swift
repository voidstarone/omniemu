import AppKit

/// The rules for editing a list of folder paths.
enum FolderListEditing {
    /// `paths` with row `row` changed to what the user typed: trimmed and
    /// tilde-expanded. Nil when nothing changed: no such row, or blank text
    /// (Remove is how a folder goes away).
    static func replacing(_ text: String?, at row: Int, in paths: [String]) -> [String]? {
        guard let text, paths.indices.contains(row), text != paths[row] else { return nil }
        let path = PreferencesModel.expandPath(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !path.isEmpty, path != paths[row] else { return nil }
        var result = paths
        result[row] = path
        return result
    }

    /// `paths` plus the added ones that are not in it yet.
    static func adding(_ added: [String], to paths: [String]) -> [String] {
        added.reduce(into: paths) { result, path in
            if !result.contains(path) { result.append(path) }
        }
    }
}

/// A titled table of folders, edited in place, with Add and Remove. It
/// reads and writes the paths through closures, so any list of folders can
/// be behind it.
@MainActor
final class FolderListSection: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    let addButton = NSButton()
    let removeButton = NSButton()
    /// Asks the user for folders, starting at the given path.
    var chooseDirectories: ((_ message: String, _ startingAt: String?) -> [URL])?

    /// Runs after the user removed the last folder.
    var onEmptied: (() -> Void)?

    private let titleLabel = PrefsLayout.sectionLabel("")
    private let hintLabel = PrefsLayout.hintLabel("")
    private let paths: () -> [String]
    private let store: ([String]) -> Void

    init(title: String, hint: String = "", height: CGFloat, paths: @escaping () -> [String], store: @escaping ([String]) -> Void) {
        self.paths = paths
        self.store = store
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.headerView = nil
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.target = self
        table.doubleAction = #selector(beginEditingCell(_:))
        table.addTableColumn(PrefsLayout.makeEditableColumn(identifier: "path", title: String(localized: "Path"), width: 360))
        PrefsLayout.configureButton(addButton, title: String(localized: "Add Folder…"), target: self, action: #selector(addFolder(_:)))
        PrefsLayout.configureButton(removeButton, title: String(localized: "Remove"), target: self, action: #selector(removeFolder(_:)))

        let scroll = PrefsLayout.makeScrollView(for: table)
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        let stack = PrefsLayout.column()
        PrefsLayout.addFullWidth(titleLabel, to: stack)
        PrefsLayout.addFullWidth(hintLabel, to: stack)
        PrefsLayout.addFullWidth(scroll, to: stack)
        stack.addArrangedSubview(PrefsLayout.buttonRow([addButton, removeButton]))
        PrefsLayout.pin(stack, to: self)
        // As tall as its content: spare height belongs below, not inside.
        bottomAnchor.constraint(equalTo: stack.bottomAnchor).isActive = true
        describe(title: title, hint: hint)
        updateButtonStates()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func describe(title: String, hint: String) {
        titleLabel.stringValue = title
        table.setAccessibilityLabel(title)
        hintLabel.stringValue = hint
        hintLabel.isHidden = hint.isEmpty
    }

    var isEnabled = true {
        didSet {
            table.isEnabled = isEnabled
            addButton.isEnabled = isEnabled
            updateButtonStates()
        }
    }

    func reload() {
        table.reloadData()
        updateButtonStates()
    }

    private func updateButtonStates() {
        removeButton.isEnabled = isEnabled && paths().indices.contains(table.selectedRow)
    }

    // MARK: - Actions

    @objc private func addFolder(_ sender: Any?) {
        addFolders()
    }

    /// Asks for folders and adds them.
    func addFolders() {
        table.commitCellEdit()
        let old = paths()
        let chosen = chooseDirectories?(String(localized: "Choose folders to add to “\(titleLabel.stringValue)”"), old.last) ?? []
        let new = FolderListEditing.adding(chosen.map(\.path), to: old)
        guard new != old else { return }
        store(new)
        table.reloadData()
        // The list may keep an order of its own.
        if let row = new.last.flatMap({ paths().firstIndex(of: $0) }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        updateButtonStates()
    }

    @objc private func removeFolder(_ sender: NSButton) {
        table.commitCellEdit()
        var paths = paths()
        guard paths.indices.contains(table.selectedRow) else { return }
        paths.remove(at: table.selectedRow)
        store(paths)
        reload()
        if paths.isEmpty { onEmptied?() }
    }

    @objc private func beginEditingCell(_ sender: Any?) {
        table.editClickedCell()
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        paths().count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        let paths = paths()
        return paths.indices.contains(row) ? paths[row] : nil
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard let new = FolderListEditing.replacing(object as? String, at: row, in: paths()) else { return }
        store(new)
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtonStates()
    }
}
