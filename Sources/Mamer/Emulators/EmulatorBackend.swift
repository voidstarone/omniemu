import Foundation

/// Everything Mamer knows about one kind of emulator, declared beside its
/// provider. Pickers, the factory, drag and drop and the choice of emulator
/// per console all read these, so a new emulator is a new descriptor plus
/// its line in `all`; none of them change.
struct EmulatorBackend: Sendable {
    /// A console the emulator runs only once the user picks it for that
    /// console.
    struct OptionalConsole: Sendable {
        let console: ConsoleCatalog.Console
        /// What can then be dragged into the library for it.
        let importExtensions: Set<String>
    }

    /// Stable, matches `EmulatorConfig.id`.
    let id: String
    let displayName: String
    let makeProvider: @MainActor @Sendable (EmulatorConfig, EmulatorProviderFactory.Dependencies) -> EmulatorProvider?
    /// Consoles a configuration of this backend produces by itself,
    /// regardless of whether games are scanned yet. MAME derives its list
    /// from the directory groups; console backends declare theirs;
    /// playlist-driven ones return [] (see `unlistedConsoles`).
    let configuredConsoles: @Sendable (_ softwareListMachines: [String], _ hasArcadeDirectories: Bool) -> [ConsoleCatalog.Console]
    /// What can be dragged into the library for this backend.
    var imports = MediaImportRule.none
    /// Consoles it may turn out to have games for, which its configuration
    /// does not tell.
    var unlistedConsoles: [ConsoleCatalog.Console] = []
    var optionalConsoles: [OptionalConsole] = []

    func configuredConsoles(of config: EmulatorConfig) -> [ConsoleCatalog.Console] {
        configuredConsoles(
            config.mediaDirectories.compactMap(\.group),
            config.mediaDirectories.contains { $0.group == nil }
        )
    }

    /// Every backend, in the order pickers show them.
    static let all: [EmulatorBackend] = [
        .mame, .pcsx2, .duckStation, .rpcs3, .retroArch, .dosboxStaging, .dolphin, .libretro,
    ]

    static func backend(id: String) -> EmulatorBackend? {
        all.first { $0.id == id }
    }
}
