import Foundation

/// The ways the library window can show its games.
enum LibraryViewMode: String, CaseIterable {
    case grid, home

    var title: String {
        switch self {
        case .grid: String(localized: "Grid")
        case .home: String(localized: "Home (library view)", defaultValue: "Home")
        }
    }

    var symbolName: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .home: "rectangle.grid.1x2"
        }
    }
}

/// Remembers how the library window was left.
protocol LibraryViewModeMemory: AnyObject {
    var mode: LibraryViewMode { get set }
    var showsFilters: Bool { get set }
}

/// App state rather than a setting, so it stays out of the config file.
final class LibraryViewModeMemoryImpl: LibraryViewModeMemory {
    static let key = "LibraryViewMode"
    static let filtersKey = "LibraryShowsFilters"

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
}

/// What the toolbar needs of the library.
@MainActor
protocol LibraryNavigating: AnyObject {
    var viewMode: LibraryViewMode { get }
    var canGoBack: Bool { get }
    var showsFilters: Bool { get }
    /// A filter or search narrows the library, seen or not.
    var isFiltering: Bool { get }
    /// Called when any of the above may have changed.
    var onNavigationChange: (() -> Void)? { get set }
    func show(_ mode: LibraryViewMode)
    func goBack()
    func toggleFilters()
}
