import AppKit

/// One checkbox row inside a facet section: title on the left, option count
/// on the right.
@MainActor
private final class FilterCheckboxRow: NSView {
    let button = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let countField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        button.translatesAutoresizingMaskIntoConstraints = false
        button.font = .systemFont(ofSize: 13)
        addSubview(button)

        countField.translatesAutoresizingMaskIntoConstraints = false
        countField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countField.textColor = .secondaryLabelColor
        countField.alignment = .right
        addSubview(countField)

        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -2),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            countField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            countField.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.trailingAnchor.constraint(lessThanOrEqualTo: countField.leadingAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var intrinsicContentSize: NSSize {
        let contentHeight = max(button.intrinsicContentSize.height, countField.intrinsicContentSize.height)
        return NSSize(width: NSView.noIntrinsicMetric, height: contentHeight + 6)
    }

    /// Shows `menu` for a right click anywhere on the row.
    func setContextMenu(_ menu: NSMenu) {
        for view in [self, button, countField] {
            view.menu = menu
        }
    }

    func configure(title: String, checked: Bool, count: Int) {
        button.title = title
        button.state = checked ? .on : .off
        countField.stringValue = "\(count)"
        invalidateIntrinsicContentSize()
    }
}

/// Desktop filter sidebar: search field, favorites toggle, then one stack of
/// checkboxes per facet (console, genre, controller, players, decade). Options
/// within a facet OR together; facets AND together. The view keeps the checked
/// option ids across reloads and reports the composed `FilterState`.
@MainActor
final class FilterSidebarView: NSView {
    private let searchField = NSSearchField()
    private let favoritesCheckbox = NSButton(checkboxWithTitle: String(localized: "★ Favorites"), target: nil, action: nil)
    private let scrollView = NSScrollView()
    private let contentStack = NSStackView()
    private var sections: [FilterFacet] = []
    private var belowFavorites: NSLayoutConstraint?
    private var belowSearch: NSLayoutConstraint?

    /// Filters left out. A filter that is hidden no longer applies; the
    /// owner reloads the games.
    var hiddenFilters: Set<SidebarFilter> = [] {
        didSet {
            guard hiddenFilters != oldValue else { return }
            let hidesFavorites = hiddenFilters.contains(.favorites)
            if hidesFavorites { favoritesCheckbox.state = .off }
            favoritesCheckbox.isHidden = hidesFavorites
            belowFavorites?.isActive = false
            belowSearch?.isActive = false
            (hidesFavorites ? belowSearch : belowFavorites)?.isActive = true
            selection.clear(hiddenFacets)
            reload(facets: sections)
        }
    }
    private var hiddenFacets: Set<FilterFacet.Name> { Set(hiddenFilters.compactMap(\.facet)) }

    /// Checked option ids per facet, preserved across reloads.
    private var selection = FilterSidebarSelection()

    /// Called when the effective filter changes (search, favorites, or any
    /// checkbox).
    var onFilterChange: (() -> Void)?

    /// Called with a console's key when its row's menu asks for a scan.
    var onScanConsole: ((String) -> Void)?

    /// The complete filter the sidebar currently expresses: search text,
    /// favorites toggle and every facet's checked options.
    var currentFilter: FilterState {
        selection.filter(
            favoritesOnly: favoritesCheckbox.state == .on,
            search: searchField.stringValue
        )
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    /// Focuses the search field and selects its text, so typing replaces
    /// the current search.
    func focusSearch() {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        if window.makeFirstResponder(searchField) {
            searchField.selectText(nil)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func build() {
        searchField.placeholderString = String(localized: "Search")
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.sendsSearchStringImmediately = true
        searchField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(searchField)

        favoritesCheckbox.target = self
        favoritesCheckbox.action = #selector(favoritesToggled)
        favoritesCheckbox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(favoritesCheckbox)

        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = document

        contentStack.orientation = .vertical
        contentStack.spacing = 4
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(contentStack)

        let belowFavorites = scrollView.topAnchor.constraint(equalTo: favoritesCheckbox.bottomAnchor, constant: 6)
        self.belowFavorites = belowFavorites
        belowSearch = scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            favoritesCheckbox.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            favoritesCheckbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),

            belowFavorites,
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            // A document shorter than the clip view gets clamped to the
            // clip's scroll origin (bottom), which made the sidebar content
            // render bottom-aligned. Force the document to always fill the
            // clip so the top-pinned stack starts at the top.
            document.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.contentView.heightAnchor),

            contentStack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 12),
            contentStack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12),
            contentStack.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
            contentStack.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor, constant: -12),
        ])
    }

    /// Rebuilds the checkbox stacks from new facet data, keeping every id
    /// that is still offered checked.
    func reload(facets: [FilterFacet]) {
        sections = facets
        let facets = facets.filter { !hiddenFacets.contains($0.name) }
        selection.retainOffered(in: facets)

        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for facet in facets where !facet.options.isEmpty {
            let header = headerLabel(facet.title)
            if let previous = contentStack.arrangedSubviews.last {
                contentStack.setCustomSpacing(12, after: previous)
            }
            contentStack.addArrangedSubview(header)
            contentStack.setCustomSpacing(2, after: header)

            for option in facet.options {
                let row = FilterCheckboxRow()
                row.configure(
                    title: option.title,
                    checked: selection.isChecked(option.id, in: facet.name),
                    count: option.count
                )
                row.button.target = self
                row.button.action = #selector(checkboxToggled(_:))
                row.button.identifier = NSUserInterfaceItemIdentifier(
                    FilterSidebarSelection.identifier(facet: facet.name, optionID: option.id)
                )
                if facet.name == .console {
                    row.setContextMenu(scanMenu(for: option))
                }
                contentStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
            }
        }
    }

    private func scanMenu(for console: FilterFacet.Option) -> NSMenu {
        let item = NSMenuItem(title: String(localized: "Scan \(console.title) Games"), action: #selector(scanConsole(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = console.id
        let menu = NSMenu()
        menu.addItem(item)
        return menu
    }

    @objc private func scanConsole(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        onScanConsole?(key)
    }

    private func headerLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title.uppercased())
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    @objc private func searchChanged() {
        onFilterChange?()
    }

    @objc private func favoritesToggled() {
        onFilterChange?()
    }

    @objc private func checkboxToggled(_ sender: NSButton) {
        guard let identifier = sender.identifier?.rawValue,
              let option = FilterSidebarSelection.parse(identifier: identifier) else { return }
        selection.setChecked(sender.state == .on, optionID: option.optionID, in: option.facet)
        onFilterChange?()
    }
}
