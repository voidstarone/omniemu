import Foundation

/// Remembers how the console view was left.
protocol ConsoleBrowserMemory: AnyObject {
    var collection: LibraryCollection { get set }
}

final class ConsoleBrowserMemoryImpl: ConsoleBrowserMemory {
    private enum Key {
        static let collection = "ConsoleViewCollection"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var collection: LibraryCollection {
        get { defaults.string(forKey: Key.collection).flatMap(LibraryCollection.init(id:)) ?? .allGames }
        set { defaults.set(newValue.id, forKey: Key.collection) }
    }
}
