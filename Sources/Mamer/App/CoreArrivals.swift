import Foundation

/// Notices when a core has been downloaded that knows a console's games
/// better than their files tell, so that they can be listed anew.
@MainActor
final class CoreArrivalsImpl {
    private let cores: LibretroCoreStore
    private let systems: [LibretroSystem]
    private let onArrival: (_ consoleKey: String) -> Void
    private var onTheirWay: Set<LibretroCoreID> = []

    init(cores: LibretroCoreStore, systems: [LibretroSystem], onArrival: @escaping (_ consoleKey: String) -> Void) {
        self.cores = cores
        self.systems = systems
        self.onArrival = onArrival
    }

    /// The store keeps it from here on.
    func watch() {
        cores.addObserver { self.check() }
    }

    private func check() {
        for system in systems {
            if cores.isInstalling(system.core) {
                onTheirWay.insert(system.core)
            } else if onTheirWay.remove(system.core) != nil, cores.failure(of: system.core) == nil {
                onArrival(system.console.key)
            }
        }
    }
}
