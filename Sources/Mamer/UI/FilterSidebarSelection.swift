import Foundation

/// AppKit-free state behind the desktop filter sidebar: the checked option
/// ids per facet, and the rule that composes them (with the favorites toggle
/// and the search text) into one `FilterState`.
struct FilterSidebarSelection: Equatable {
    /// Checked option ids per facet, preserved across reloads.
    private(set) var checked: [FilterFacet.Name: Set<String>] = [:]

    /// Drops checked ids the new facets no longer offer; ids that are still
    /// offered stay checked.
    mutating func retainOffered(in facets: [FilterFacet]) {
        for facet in facets {
            let offered = Set(facet.options.map(\.id))
            checked[facet.name] = checked[facet.name]?.intersection(offered) ?? []
        }
    }

    /// Unchecks everything in `facets`.
    mutating func clear(_ facets: Set<FilterFacet.Name>) {
        facets.forEach { checked[$0] = nil }
    }

    func isChecked(_ optionID: String, in facet: FilterFacet.Name) -> Bool {
        checked[facet]?.contains(optionID) == true
    }

    mutating func setChecked(_ isChecked: Bool, optionID: String, in facet: FilterFacet.Name) {
        var selected = checked[facet] ?? []
        if isChecked {
            selected.insert(optionID)
        } else {
            selected.remove(optionID)
        }
        checked[facet] = selected
    }

    /// The complete filter: facet selections plus the favorites toggle and
    /// the search text, so no caller has to patch a field in afterwards.
    func filter(favoritesOnly: Bool, search: String) -> FilterState {
        var state = FilterState()
        state.favoritesOnly = favoritesOnly
        state.search = search
        state.consoles = checked[.console] ?? []
        state.genres = checked[.genre] ?? []
        state.controllers = Set((checked[.controller] ?? []).compactMap(ControllerKind.init(rawValue:)))
        state.playerCounts = Set((checked[.players] ?? []).compactMap(PlayerCount.init(rawValue:)))
        state.decades = checked[.decade] ?? []
        return state
    }

    // MARK: - Checkbox identifiers

    /// Identifier carried by one option checkbox: "<facet>|<option id>".
    static func identifier(facet: FilterFacet.Name, optionID: String) -> String {
        "\(facet.rawValue)|\(optionID)"
    }

    /// Inverse of `identifier(facet:optionID:)`; nil for anything else. The
    /// option id may itself contain "|".
    static func parse(identifier: String) -> (facet: FilterFacet.Name, optionID: String)? {
        let parts = identifier.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let facet = FilterFacet.Name(rawValue: parts[0]) else { return nil }
        return (facet, parts[1])
    }
}
