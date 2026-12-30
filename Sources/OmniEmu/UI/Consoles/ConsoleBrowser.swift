import AppKit

/// The library's console view, modelled on OpenEmu's: a list of consoles to
/// pick one from, its games, and what to do about a console without any. Owns the views and which games they show; the
/// library controller places them and acts on the games.
@MainActor
final class ConsoleBrowser {
    let listView: ConsoleListView
    let emptyView: EmptyConsoleView

    /// Called when other games are to be shown.
    var onChange: (() -> Void)?

    private(set) var collection: LibraryCollection
    private let memory: ConsoleBrowserMemory
    private let history: PlayHistoryReading
    private let supported: [ConsoleCatalog.Console]
    private var historyToken: UUID?

    /// - Parameter supported: Consoles listed even without games.
    init(
        memory: ConsoleBrowserMemory, history: PlayHistoryReading, icons: ConsoleIconLoading, setup: ConsolePlayerSetup,
        supported: [ConsoleCatalog.Console]
    ) {
        self.memory = memory
        self.history = history
        self.supported = supported
        collection = memory.collection
        listView = ConsoleListView(icons: icons)
        emptyView = EmptyConsoleView(setup: setup, icons: icons)
        listView.onSelect = { [weak self] in self?.select($0) }
        historyToken = history.addObserver { [weak self] in
            if self?.collection == .recentlyPlayed { self?.onChange?() }
        }
    }

    func select(_ collection: LibraryCollection) {
        guard collection != self.collection else { return }
        self.collection = collection
        memory.collection = collection
        onChange?()
    }

    /// Lists the consoles again, also those the other views leave out. Before the games: a console may
    /// be gone.
    func reload(from library: GameLibrary) {
        let list = ConsoleList(listed: library.everyConsole, supported: supported, names: library.consoleNames)
        if list.row(of: collection) == nil { collection = .allGames }
        listView.show(list, selecting: collection)
    }

    func games(in library: GameLibrary, search: String) -> [GameDefinition] {
        collection.arrange(library.filteredFromEveryConsole(collection.filter(search: search)), lastPlayed: history.lastPlayed)
    }

    /// What there are no games of, whatever is searched for; nil when there
    /// are some. A collection waits for the user to fill it.
    private var emptySubject: EmptyConsoleView.Subject? {
        guard let item = listView.list?.item(collection), item.count == 0 else { return nil }
        guard let key = collection.consoleKey else { return .library }
        return .console(ConsoleCatalog.Console(key: key, title: item.title))
    }

    /// The listed consoles without games.
    var emptyConsoles: [ConsoleCatalog.Console] {
        (listView.list?.rows ?? []).compactMap(\.item).compactMap { item in
            guard item.count == 0, let key = item.collection.consoleKey else { return nil }
            return ConsoleCatalog.Console(key: key, title: item.title)
        }
    }

    var isEmpty: Bool { emptySubject != nil }

    /// Has the view for empty consoles follow the one picked.
    func renderEmptyView() { emptyView.show(emptySubject) }

    /// Call from the owner; `deinit` must not hop onto the main actor.
    func tearDown() {
        historyToken.map(history.removeObserver)
        historyToken = nil
    }
}
