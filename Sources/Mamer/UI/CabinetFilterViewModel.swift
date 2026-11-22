import Foundation

/// One chip in the cabinet filter strip. Plain model; the view layer maps it
/// to a `FilterChipView`.
struct CabinetFilterChip: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case toggleFavorites
        /// Switches the chip row beneath the category buttons to this facet.
        case selectCategory(facet: FilterFacet.Name)
        case toggle(facet: FilterFacet.Name, id: String)
    }

    let title: String
    let isActive: Bool
    let action: Action
}

/// Cabinet chip-strip state: the current filter plus two chip rows — a
/// category row (quick toggles and one shootable button per facet) and the
/// option chips for the selected category. AppKit-free so the filter rules
/// can be tested directly. Chips toggle a facet option; options within a
/// facet OR together, facets AND together.
struct CabinetFilterViewModel {
    private let facets: [FilterFacet]
    private(set) var state: FilterState
    /// Facet whose options fill the chip row beneath the category buttons.
    /// Nil only when no facet has options.
    private(set) var selectedCategory: FilterFacet.Name?
    /// Row 0 = quick toggles + category buttons, row 1 = the selected
    /// category's option chips (empty when no category is selectable).
    private(set) var rows: [[CabinetFilterChip]]

    init(
        facets: [FilterFacet],
        state: FilterState = .all,
        selectedCategory: FilterFacet.Name? = nil
    ) {
        self.facets = facets
        self.state = state
        self.selectedCategory = Self.clamped(selectedCategory, facets: facets)
        self.rows = Self.makeRows(facets: facets, state: state, selectedCategory: self.selectedCategory)
    }

    mutating func apply(_ action: CabinetFilterChip.Action) {
        switch action {
        case .toggleFavorites:
            state.favoritesOnly.toggle()
        case .selectCategory(let facet):
            selectedCategory = Self.clamped(facet, facets: facets)
        case .toggle(let facet, let id):
            toggle(id, in: facet)
        }
        rows = Self.makeRows(facets: facets, state: state, selectedCategory: selectedCategory)
        // The cabinet never searches; keep the state normalized for callers
        // that feed it straight into `GameLibrary.filtered`.
        state.search = ""
    }

    /// Restricts the grid to the given controller choice, or clears the
    /// restriction for nil. Driven by the control selector panel's docked
    /// controllers; not represented by a chip row.
    mutating func setControlChoice(_ choice: ControlChoice?) {
        state.lightGunOnly = choice == .lightGun
        if let kind = choice.flatMap(\.controllerKind) {
            state.controllers = [kind]
        } else {
            state.controllers = []
        }
        rows = Self.makeRows(facets: facets, state: state, selectedCategory: selectedCategory)
    }

    private mutating func toggle(_ id: String, in facet: FilterFacet.Name) {
        switch facet {
        case .console:
            if state.consoles.remove(id) == nil { state.consoles.insert(id) }
        case .genre:
            if state.genres.remove(id) == nil { state.genres.insert(id) }
        case .controller:
            guard let kind = ControllerKind(rawValue: id) else { return }
            if state.controllers.remove(kind) == nil { state.controllers.insert(kind) }
        case .decade:
            if state.decades.remove(id) == nil { state.decades.insert(id) }
        }
    }

    /// Keeps the requested selection when that facet still has options;
    /// otherwise falls back to the first facet that does (or nil).
    private static func clamped(_ requested: FilterFacet.Name?, facets: [FilterFacet]) -> FilterFacet.Name? {
        let available = facets.filter { !$0.options.isEmpty }
        if let requested, available.contains(where: { $0.name == requested }) {
            return requested
        }
        return available.first?.name
    }

    private static func makeRows(
        facets: [FilterFacet],
        state: FilterState,
        selectedCategory: FilterFacet.Name?
    ) -> [[CabinetFilterChip]] {
        let categories = facets.filter { !$0.options.isEmpty }
        let categoryRow = [
            CabinetFilterChip(title: "★ Favorites", isActive: state.favoritesOnly, action: .toggleFavorites),
        ] + categories.map { facet in
            CabinetFilterChip(
                title: facet.title,
                isActive: facet.name == selectedCategory,
                action: .selectCategory(facet: facet.name)
            )
        }
        let chipsRow = categories
            .first { $0.name == selectedCategory }
            .map { facet in
                facet.options.map { option in
                    CabinetFilterChip(
                        title: option.title,
                        isActive: isChecked(option.id, in: facet.name, state: state),
                        action: .toggle(facet: facet.name, id: option.id)
                    )
                }
            } ?? []
        return [categoryRow, chipsRow]
    }

    private static func isChecked(_ id: String, in facet: FilterFacet.Name, state: FilterState) -> Bool {
        switch facet {
        case .console: return state.consoles.contains(id)
        case .genre: return state.genres.contains(id)
        case .controller: return ControllerKind(rawValue: id).map { state.controllers.contains($0) } ?? false
        case .decade: return state.decades.contains(id)
        }
    }
}
