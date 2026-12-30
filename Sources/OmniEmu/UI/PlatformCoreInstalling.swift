import Foundation

/// The built-in player's core for one platform, as the Platforms tab shows it.
struct PlatformCore: Equatable {
    enum State: Equatable {
        case missing
        /// Not here, and only the user can put it in `folder`.
        case bringYourOwn(file: String, folder: String)
        case downloading
        case failed(String)
        case installed
    }

    let name: String
    let credit: SoftwareCredit
    var source: LibretroCoreSource? = .libretro
    let state: State
}

/// Downloads the cores that run games inside OmniEmu, on request.
@MainActor
protocol PlatformCoreInstalling: AnyObject {
    /// Nil when the built-in player cannot run the platform.
    func core(for consoleKey: String) -> PlatformCore?
    func install(consoleKey: String)
    /// Runs `handler` whenever a download starts or ends.
    func observeCores(_ handler: @escaping @MainActor () -> Void)
}

@MainActor
final class PlatformCoreInstallerImpl: PlatformCoreInstalling {
    private let cores: LibretroCoreStore
    /// Where the player looks for cores.
    private let folder: URL

    init(cores: LibretroCoreStore, folder: URL) {
        self.cores = cores
        self.folder = folder
    }

    func core(for consoleKey: String) -> PlatformCore? {
        guard let system = LibretroSystem.system(forConsoleKey: consoleKey) else { return nil }
        return PlatformCore(name: system.core.displayName, credit: system.core.credit, source: system.core.source, state: state(of: system.core))
    }

    private func state(of core: LibretroCoreID) -> PlatformCore.State {
        if cores.installedCore(core) != nil { return .installed }
        if cores.isInstalling(core) { return .downloading }
        guard core.source != nil else {
            return .bringYourOwn(file: core.fileName, folder: (folder.path as NSString).abbreviatingWithTildeInPath)
        }
        return cores.failure(of: core).map(PlatformCore.State.failed) ?? .missing
    }

    func install(consoleKey: String) {
        LibretroSystem.system(forConsoleKey: consoleKey).map { cores.install($0.core) }
    }

    func observeCores(_ handler: @escaping @MainActor () -> Void) {
        cores.addObserver(handler)
    }
}
