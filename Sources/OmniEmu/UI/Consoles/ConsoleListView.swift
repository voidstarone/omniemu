import AppKit

/// The console view's sidebar: every console, then the collections. One is
/// always selected.
@MainActor
final class ConsoleListView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var onSelect: ((LibraryCollection) -> Void)?
    /// Called with a console's key when its row's menu asks for a scan.
    var onScanConsole: ((String) -> Void)?

    let table = NSTableView()
    private(set) var list: ConsoleList?
    private let icons: ConsoleIconLoading
    /// Set while the selection changes by itself.
    private var isReloading = false

    init(icons: ConsoleIconLoading) {
        self.icons = icons
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("console")))
        table.headerView = nil
        table.style = .sourceList
        table.rowSizeStyle = .custom
        table.floatsGroupRows = false
        table.allowsEmptySelection = false
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(String(localized: "Consoles"))
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func show(_ list: ConsoleList, selecting collection: LibraryCollection) {
        isReloading = true
        defer { isReloading = false }
        if list != self.list {
            self.list = list
            table.reloadData()
        }
        if let row = list.row(of: collection), row != table.selectedRow {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            if window != nil { table.scrollRowToVisible(row) }
        }
    }

    private func row(at index: Int) -> ConsoleList.Row? {
        list.flatMap { $0.rows.indices.contains(index) ? $0.rows[index] : nil }
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { list?.rows.count ?? 0 }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { self.row(at: row)?.item == nil }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { self.row(at: row)?.item != nil }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { self.row(at: row)?.item == nil ? 24 : 28 }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch self.row(at: row) {
        case .header(let title): ConsoleHeaderCell(title: title)
        case .item(let item): ConsoleItemCell(item, icons: icons)
        case nil: nil
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading, let item = row(at: table.selectedRow)?.item else { return }
        onSelect?(item.collection)
    }

    // MARK: - Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let item = row(at: table.clickedRow)?.item, let key = item.collection.consoleKey else { return }
        let scan = NSMenuItem(title: String(localized: "Scan \(item.title) Games"), action: #selector(scanConsole(_:)), keyEquivalent: "")
        scan.target = self
        scan.representedObject = key
        menu.addItem(scan)
    }

    @objc private func scanConsole(_ sender: NSMenuItem) {
        (sender.representedObject as? String).map { onScanConsole?($0) }
    }
}

@MainActor
private final class ConsoleHeaderCell: NSTableCellView {
    init(title: String) {
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }
}

@MainActor
private final class ConsoleItemCell: NSTableCellView {
    init(_ item: ConsoleList.Item, icons: ConsoleIconLoading) {
        super.init(frame: .zero)
        let picture = NSImageView()
        picture.image = NSImage(systemSymbolName: item.collection.symbolName, accessibilityDescription: nil)
        picture.imageScaling = .scaleProportionallyUpOrDown
        let label = NSTextField(labelWithString: item.title)
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let count = NSTextField(labelWithString: item.count.map { $0 > 0 ? String($0) : "" } ?? "")
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        for view in [picture, label, count] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        textField = label
        imageView = picture
        NSLayoutConstraint.activate([
            picture.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            picture.centerYAnchor.constraint(equalTo: centerYAnchor),
            picture.widthAnchor.constraint(equalToConstant: 22),
            picture.heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: picture.trailingAnchor, constant: 7),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            count.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 6),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        guard let key = item.collection.consoleKey else { return }
        Task { [weak picture] in
            if let icon = await icons.icon(for: key) { picture?.image = icon }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }
}

extension LibraryCollection {
    /// For a console, until its picture is there.
    var symbolName: String {
        switch self {
        case .allGames: "square.stack"
        case .recentlyPlayed: "clock"
        case .favorites: "star"
        case .console: "gamecontroller"
        }
    }
}
