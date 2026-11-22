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

    func configure(title: String, checked: Bool, count: Int) {
        button.title = title
        button.state = checked ? .on : .off
        countField.stringValue = "\(count)"
        invalidateIntrinsicContentSize()
    }
}

/// Desktop filter sidebar: search field, favorites toggle, then one stack of
/// checkboxes per facet (console, genre, controller, decade). Options within
/// a facet OR together; facets AND together. The view keeps the checked
/// option ids across reloads and reports the composed `FilterState`.
@MainActor
final class FilterSidebarView: NSView {
    private let searchField = NSSearchField()
    private let favoritesCheckbox = NSButton(checkboxWithTitle: "★ Favorites", target: nil, action: nil)
    private let scrollView = NSScrollView()
    private let contentStack = NSStackView()
    private var sections: [FilterFacet] = []

    /// Checked option ids per facet, preserved across reloads.
    private var checked: [FilterFacet.Name: Set<String>] = [:]

    /// Called when the effective filter changes (search, favorites, or any
    /// checkbox).
    var onFilterChange: (() -> Void)?

    var searchText: String { searchField.stringValue }

    /// The filter composed from the current checkbox states.
    var filter: FilterState {
        var state = FilterState()
        state.favoritesOnly = favoritesCheckbox.state == .on
        state.consoles = checked[.console] ?? []
        state.genres = checked[.genre] ?? []
        state.controllers = Set((checked[.controller] ?? []).compactMap(ControllerKind.init(rawValue:)))
        state.decades = checked[.decade] ?? []
        return state
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func build() {
        searchField.placeholderString = "Search"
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

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            favoritesCheckbox.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            favoritesCheckbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),

            scrollView.topAnchor.constraint(equalTo: favoritesCheckbox.bottomAnchor, constant: 6),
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
        for facet in facets {
            let offered = Set(facet.options.map(\.id))
            checked[facet.name] = checked[facet.name]?.intersection(offered) ?? []
        }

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
                    checked: checked[facet.name]?.contains(option.id) == true,
                    count: option.count
                )
                row.button.target = self
                row.button.action = #selector(checkboxToggled(_:))
                row.button.identifier = NSUserInterfaceItemIdentifier("\(facet.name.rawValue)|\(option.id)")
                contentStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
            }
        }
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
        guard let identifier = sender.identifier?.rawValue else { return }
        let parts = identifier.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let facet = FilterFacet.Name(rawValue: parts[0]) else { return }
        var selected = checked[facet] ?? []
        if sender.state == .on {
            selected.insert(parts[1])
        } else {
            selected.remove(parts[1])
        }
        checked[facet] = selected
        onFilterChange?()
    }
}
