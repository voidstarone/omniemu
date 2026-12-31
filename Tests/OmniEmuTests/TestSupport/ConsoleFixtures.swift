import Clocks
import AppKit
@testable import OmniEmu

final class FixedConsoleMemory: ConsoleBrowserMemory {
    var collection = LibraryCollection.allGames
}

@MainActor
final class NoConsoleIcons: ConsoleIconLoading {
    func icon(for consoleKey: String) async -> NSImage? { nil }
}

/// Offers the core until it is asked for, and the BIOS until it is given.
@MainActor
final class FakeConsoleSetup: ConsolePlayerSetup {
    var state = PlatformCore.State.missing
    var hasBIOS = false
    private(set) var actions: [PlatformPlayerGuide.Action] = []
    private(set) var added: [URL] = []
    private(set) var settings: [String] = []
    private var handlers: [@MainActor () -> Void] = []

    func guide(for console: ConsoleCatalog.Console) async -> PlatformPlayerGuide? {
        guard let system = LibretroSystem.system(forConsoleKey: console.key) else { return nil }
        return PlatformPlayerGuide(
            platform: console.title,
            core: PlatformCore(name: system.core.displayName, credit: system.core.credit, state: state),
            bios: system.firmware.isEmpty ? nil : PlatformBIOS(
                files: [.init(name: "bios.bin", region: nil, isInstalled: hasBIOS)], acceptsAnyVersion: false, size: 512,
                isReady: hasBIOS, isSearching: false, note: nil
            ),
            isInUse: true
        )
    }

    func perform(_ action: PlatformPlayerGuide.Action, for console: ConsoleCatalog.Console) {
        actions.append(action)
        if action == .downloadCore { state = .installed }
    }

    func addBIOS(_ files: [URL], for console: ConsoleCatalog.Console) { added += files }
    func showEmulators(for console: ConsoleCatalog.Console) { settings.append(console.key) }
    func observe(_ handler: @escaping @MainActor () -> Void) { handlers.append(handler) }
    func changed() { handlers.forEach { $0() } }
}

@MainActor
extension ConsoleBrowser {
    static func fixture(
        paths: AppPaths = .fixture, fs: FakeFS = FakeFS(), memory: ConsoleBrowserMemory = FixedConsoleMemory(),
        history: PlayHistoryReading? = nil, setup: ConsolePlayerSetup = FakeConsoleSetup()
    ) -> ConsoleBrowser {
        ConsoleBrowser(
            memory: memory, history: history ?? PlayHistoryStore(paths: paths, fs: fs, clock: StubDateClock { Date(timeIntervalSince1970: 0) }),
            icons: NoConsoleIcons(), setup: setup, supported: LibretroSystem.all.map(\.console)
        )
    }
}
