import Foundation

/// A filter the library's sidebar can offer, for choosing which it does.
/// Search is not one of them: it is always there.
enum SidebarFilter: String, CaseIterable {
    case favorites, console, genre, controller, players, decade

    /// The stack of checkboxes it stands for; nil for the favorites box.
    var facet: FilterFacet.Name? { FilterFacet.Name(rawValue: rawValue) }

    var title: String { facet?.title ?? String(localized: "Favorites") }

    /// Ids of filters this version does not know are ignored.
    static func set(ids: [String]) -> Set<SidebarFilter> {
        Set(ids.compactMap(SidebarFilter.init))
    }
}
