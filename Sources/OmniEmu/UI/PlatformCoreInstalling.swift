import Foundation

/// The built-in player's core for one platform, as the Platforms tab shows it.
struct PlatformCore: Equatable {
    enum State: Equatable {
        case missing
        case downloading
        case failed(String)
        case installed
    }

    let name: String
    let credit: SoftwareCredit
    let state: State
}

/// Downloads the cores that run games inside OmniEmu, on request.
@MainActor
protocol PlatformCoreInstalling: AnyObject {
    /// Nil when the built-in player cannot run the platform.
    func core(for consoleKey: String) -> PlatformCore?
    /// The core's name alone, which needs no look at the disk.
    func coreName(for consoleKey: String) -> String?
    func install(consoleKey: String)
    /// Runs `handler` whenever a download starts or ends.
    func observeCores(_ handler: @escaping @MainActor () -> Void)
}

@MainActor
final class PlatformCoreInstallerImpl: PlatformCoreInstalling {
    private let cores: LibretroCoreStore

    init(cores: LibretroCoreStore) {
        self.cores = cores
    }

    func core(for consoleKey: String) -> PlatformCore? {
        guard let system = LibretroSystem.system(forConsoleKey: consoleKey) else { return nil }
        return PlatformCore(name: system.core.displayName, credit: system.core.credit, state: state(of: system.core))
    }

    func coreName(for consoleKey: String) -> String? {
        LibretroSystem.system(forConsoleKey: consoleKey)?.core.displayName
    }

    private func state(of core: LibretroCoreID) -> PlatformCore.State {
        if cores.installedCore(core) != nil { return .installed }
        if cores.isInstalling(core) { return .downloading }
        return cores.failure(of: core).map(PlatformCore.State.failed) ?? .missing
    }

    func install(consoleKey: String) {
        LibretroSystem.system(forConsoleKey: consoleKey).map { cores.install($0.core) }
    }

    func observeCores(_ handler: @escaping @MainActor () -> Void) {
        cores.addObserver(handler)
    }
}
