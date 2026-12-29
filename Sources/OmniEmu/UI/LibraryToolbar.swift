import AppKit

/// The library window's toolbar: the filters, Back, and the switch between its views.
@MainActor
final class LibraryToolbar: NSObject, NSToolbarDelegate, NSToolbarItemValidation {
    static let filters = NSToolbarItem.Identifier("library.filters")
    static let back = NSToolbarItem.Identifier("library.back")
    static let viewMode = NSToolbarItem.Identifier("library.viewMode")

    let toolbar = NSToolbar(identifier: "library")
    private unowned let library: LibraryNavigating
    private let modes = LibraryViewMode.allCases
    private weak var viewModeItem: NSToolbarItemGroup?
    private weak var filtersItem: NSToolbarItem?

    init(library: LibraryNavigating) {
        self.library = library
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        library.onNavigationChange = { [weak self] in self?.refresh() }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.filters, Self.back, .flexibleSpace, Self.viewMode]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch identifier {
        case Self.filters: makeFiltersItem()
        case Self.back: makeBackItem()
        case Self.viewMode: makeViewModeItem()
        default: nil
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        item.itemIdentifier == Self.back ? library.canGoBack : true
    }

    private func makeFiltersItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: Self.filters)
        item.label = String(localized: "Filters")
        item.isBordered = true
        item.isNavigational = true
        item.target = self
        item.action = #selector(toggleFilters(_:))
        filtersItem = item
        refresh()
        return item
    }

    /// Filled while something is filtered out, which hidden filters would
    /// otherwise not tell.
    private func refreshFiltersItem() {
        let title = LibraryFiltersText.toggleTitle(showsFilters: library.showsFilters)
        filtersItem?.toolTip = title
        filtersItem?.image = NSImage(
            systemSymbolName: library.isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle",
            accessibilityDescription: title
        )
    }

    private func makeBackItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: Self.back)
        item.label = String(localized: "Back")
        item.toolTip = item.label
        item.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: item.label)
        item.isBordered = true
        item.isNavigational = true
        item.target = self
        item.action = #selector(goBack(_:))
        return item
    }

    private func makeViewModeItem() -> NSToolbarItem {
        let group = NSToolbarItemGroup(
            itemIdentifier: Self.viewMode,
            images: modes.map { NSImage(systemSymbolName: $0.symbolName, accessibilityDescription: $0.title) ?? NSImage() },
            selectionMode: .selectOne,
            labels: modes.map(\.title),
            target: self,
            action: #selector(changeViewMode(_:))
        )
        group.label = String(localized: "View menu", defaultValue: "View")
        for (item, mode) in zip(group.subitems, modes) { item.toolTip = mode.title }
        viewModeItem = group
        refresh()
        return group
    }

    private func refresh() {
        refreshFiltersItem()
        viewModeItem?.selectedIndex = modes.firstIndex(of: library.viewMode) ?? 0
        toolbar.validateVisibleItems()
    }

    @objc private func toggleFilters(_ sender: Any?) {
        library.toggleFilters()
    }

    @objc private func goBack(_ sender: Any?) {
        library.goBack()
    }

    @objc private func changeViewMode(_ sender: NSToolbarItemGroup) {
        guard modes.indices.contains(sender.selectedIndex) else { return }
        library.show(modes[sender.selectedIndex])
    }
}

enum LibraryFiltersText {
    static func toggleTitle(showsFilters: Bool) -> String {
        showsFilters ? String(localized: "Hide Filters") : String(localized: "Show Filters")
    }
}
