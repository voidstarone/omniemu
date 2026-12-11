import Foundation

/// A backend that can enumerate playable games and launch them.
/// One provider per emulator (MAME, PCSX2, ...). The library UI never talks
/// to emulators directly; it only sees this protocol.
@MainActor
protocol EmulatorProvider: AnyObject {
    /// Stable backend id, matches `EmulatorConfig.id`.
    var id: String { get }
    var displayName: String { get }
    /// Launcher capable of running games from this provider.
    var launcher: GameLauncher { get }
    /// Enumerates games present on disk with metadata merged in.
    /// Only games actually available are returned. Completion runs on the
    /// main actor.
    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void)
}

/// A backend whose emulator installs packages (PS3 .pkg files) into its
/// own storage; installed games then list through `loadGames`.
@MainActor
protocol PackageInstallingProvider: EmulatorProvider {
    var packageInstaller: PackageInstalling { get }
}
