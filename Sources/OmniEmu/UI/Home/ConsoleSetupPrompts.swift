import AppKit
import Observation

/// What is still to be done before consoles' games run in the built-in
/// player, for the beginning of their shelves.
@MainActor
@Observable
final class ConsoleSetupPrompts {
    /// Goes up when the steps should be looked up again.
    private(set) var revision = 0
    private var unfinished: [String: [PlatformPlayerGuide.Step]] = [:]
    @ObservationIgnored private let setup: ConsolePlayerSetup
    @ObservationIgnored private let icons: ConsoleIconLoading

    init(setup: ConsolePlayerSetup, icons: ConsoleIconLoading) {
        self.setup = setup
        self.icons = icons
        setup.observe { [weak self] in self?.reload() }
    }

    func reload() { revision += 1 }

    /// Empty until they were looked up, so nothing flashes by.
    func steps(for shelf: HomeShelf) -> [PlatformPlayerGuide.Step] {
        guard shelf.needsPlayer, let console = shelf.console else { return [] }
        return unfinished[console.key] ?? []
    }

    func lookUp(_ shelf: HomeShelf) async {
        guard shelf.needsPlayer, let console = shelf.console else { return }
        let steps = await setup.guide(for: console)?.unfinishedSetup ?? []
        guard !Task.isCancelled, steps != unfinished[console.key] else { return }
        unfinished[console.key] = steps
    }

    func icon(for console: ConsoleCatalog.Console) async -> NSImage? { await icons.icon(for: console.key) }

    func perform(_ action: PlatformPlayerGuide.Action, for console: ConsoleCatalog.Console) {
        setup.perform(action, for: console)
    }

    func addBIOS(_ files: [URL], for console: ConsoleCatalog.Console) { setup.addBIOS(files, for: console) }
}
