import Foundation

/// How a docked controller restricts the library grid. Each rule owns its
/// own corner of `FilterState`; a new kind of restriction is a new
/// conforming type, not an edit to the existing ones.
protocol ControlFilter: Sendable {
    /// Replaces any previous control-choice restriction in `state` with
    /// this one.
    func apply(to state: inout FilterState)
    /// True when `state` is restricted exactly as `apply` leaves it.
    func isApplied(in state: FilterState) -> Bool
}

/// The control-choice restriction slots of `FilterState`, shared by every
/// rule so each one starts from a clean slate.
enum ControlFilterState {
    /// Clears every control-choice restriction from `state`.
    static func clear(_ state: inout FilterState) {
        state.lightGunOnly = false
        state.controllers = []
    }

    /// True when `state` carries no control-choice restriction.
    static func isClear(_ state: FilterState) -> Bool {
        !state.lightGunOnly && state.controllers.isEmpty
    }
}

/// Light-gun games through the dedicated `lightGunOnly` flag, so curated
/// console light-gun titles (which carry no raw control strings) join the
/// arcade gun games.
struct LightGunFilter: ControlFilter {
    func apply(to state: inout FilterState) {
        ControlFilterState.clear(&state)
        state.lightGunOnly = true
    }

    func isApplied(in state: FilterState) -> Bool {
        state.lightGunOnly && state.controllers.isEmpty
    }
}

/// Games in one controller bucket.
struct ControllerKindFilter: ControlFilter {
    let kind: ControllerKind

    func apply(to state: inout FilterState) {
        ControlFilterState.clear(&state)
        state.controllers = [kind]
    }

    func isApplied(in state: FilterState) -> Bool {
        !state.lightGunOnly && state.controllers == [kind]
    }
}

/// One docked controller the control-selector panel can mount: what it is
/// called, how it filters the grid, and the 3D prop that stands for it.
/// Selecting it filters the grid; selecting it again clears the filter.
/// Mutually exclusive — mounting one deselects the others.
///
/// A plain value composed from protocols: the filter rule and the prop are
/// supplied by the entry, so no code switches over which controller it is.
struct ControlChoice: Identifiable, Sendable {
    /// Stable identifier persisted in the config's hidden-choice list.
    let id: String
    let title: String
    let filter: any ControlFilter
    let prop: any SelectorProp

    /// Marquee flash text shown when the choice restricts the grid.
    var filterMarquee: String {
        String(localized: "\(title) games")
    }
}

extension ControlChoice: Hashable {
    static func == (lhs: ControlChoice, rhs: ControlChoice) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// The docked controllers available to the control-selector panel and the
/// Settings checkboxes, in panel order (left to right). Injected, so the
/// panel, filter wiring and Settings never name a specific controller:
/// adding one means adding a `SelectorProp` type and registering a
/// `ControlChoice` where the catalog is composed.
struct ControlChoiceCatalog: Sendable {
    let choices: [ControlChoice]

    /// The entries not listed in `hiddenIDs`, in catalog order. Unknown ids
    /// are ignored, so a config naming a since-removed choice still loads.
    func visible(hiding hiddenIDs: [String]) -> [ControlChoice] {
        let hidden = Set(hiddenIDs)
        return choices.filter { !hidden.contains($0.id) }
    }

    func choice(withID id: String) -> ControlChoice? {
        choices.first { $0.id == id }
    }
}
