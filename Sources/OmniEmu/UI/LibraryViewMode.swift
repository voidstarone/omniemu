import Foundation

/// The ways the library window can show its games.
enum LibraryViewMode: String, CaseIterable {
    case grid, home, consoles

    var title: String {
        switch self {
        case .grid: String(localized: "Grid")
        case .home: String(localized: "Home (library view)", defaultValue: "Home")
        case .consoles: String(localized: "Consoles")
        }
    }

    var symbolName: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .home: "rectangle.grid.1x2"
        case .consoles: "gamecontroller"
        }
    }

    /// The sidebar lists consoles to pick one from instead of filters.
    var listsConsoles: Bool { self == .consoles }
    /// Games are tiles of the library's own, not shelves.
    var showsTiles: Bool { self != .home }
}

/// Remembers how the library window was left.
protocol LibraryViewModeMemory: AnyObject {
    var mode: LibraryViewMode { get set }
    var showsFilters: Bool { get set }
    /// Size of the games in every view, relative to the usual one.
    var tileScale: Double { get set }
}

/// How far the size of the games can be changed.
enum GameTileScale {
    static let range = 0.5 ... 1.8

    static func clamped(_ scale: Double) -> Double { min(max(scale, range.lowerBound), range.upperBound) }
}

/// App state rather than a setting, so it stays out of the config file.
final class LibraryViewModeMemoryImpl: LibraryViewModeMemory {
    static let key = "LibraryViewMode"
    static let filtersKey = "LibraryShowsFilters"
    static let tileScaleKey = "LibraryTileScale"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var mode: LibraryViewMode {
        get { defaults.string(forKey: Self.key).flatMap(LibraryViewMode.init) ?? .home }
        set { defaults.set(newValue.rawValue, forKey: Self.key) }
    }

    var showsFilters: Bool {
        get { defaults.object(forKey: Self.filtersKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.filtersKey) }
    }

    var tileScale: Double {
        get { GameTileScale.clamped(defaults.object(forKey: Self.tileScaleKey) as? Double ?? 1) }
        set { defaults.set(GameTileScale.clamped(newValue), forKey: Self.tileScaleKey) }
    }
}

/// What the toolbar needs of the library.
@MainActor
protocol LibraryNavigating: BackNavigating {
    var viewMode: LibraryViewMode { get }
    var showsFilters: Bool { get }
    /// A filter of the sidebar narrows the library, seen or not.
    var isFiltering: Bool { get }
    /// What is searched for, in whichever view.
    var search: String { get set }
    /// Called when the user asks for the search field.
    var onSearchRequest: (() -> Void)? { get set }
    /// Called when any of the above may have changed.
    var onNavigationChange: (() -> Void)? { get set }
    func show(_ mode: LibraryViewMode)
    func toggleFilters()
}
