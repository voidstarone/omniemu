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

    /// Folders that belong to the emulator rather than to a platform.
    struct OwnFolders: Sendable {
        let title: String
        let hint: String
    }

    /// How consoles are named in the group hint of a media directory.
    struct FolderGroups: Sendable {
        var group: @Sendable (_ consoleKey: String) -> String? = { _ in nil }
        var consoleKey: @Sendable (_ group: String) -> String? = { _ in nil }
    }

    /// Stable, matches `EmulatorConfig.id`.
    let id: String
    let displayName: String
    let makeProvider: @MainActor @Sendable (EmulatorConfig, EmulatorProviderFactory.Dependencies) -> EmulatorProvider?
    /// Consoles it runs without being picked for them.
    let consoles: [ConsoleCatalog.Console]
    /// Where the emulator is inside the running Mamer, for one that ships
    /// with it; nil for one the user installs. Asked for each time and
    /// never saved: it moves whenever Mamer does.
    var bundledExecutable: (@Sendable () -> String)?
    /// What can be dragged into the library for this backend.
    var imports = MediaImportRule.none
    /// Consoles it may turn out to have games for, which its configuration
    /// does not tell.
    var unlistedConsoles: [ConsoleCatalog.Console] = []
    var optionalConsoles: [OptionalConsole] = []
    /// Runs platforms the catalog has no console for.
    var runsUncataloguedConsoles = false
    /// Scans the folders of the platforms it runs.
    var scansPlatformFolders = true
    var ownFolders: OwnFolders?
    var folderGroups = FolderGroups()

    /// Runs the console without being picked, from the platform's folders.
    func runsByDefault(_ key: String) -> Bool {
        consoles.contains { $0.key == key } || (runsUncataloguedConsoles && !ConsoleCatalog.isKnown(key))
    }

    func runsUnpicked(_ key: String) -> Bool {
        runsByDefault(key) || unlistedConsoles.contains { $0.key == key }
    }

    func isOptional(_ key: String) -> Bool {
        optionalConsoles.contains { $0.console.key == key }
    }

    func canRun(_ key: String) -> Bool {
        runsUnpicked(key) || isOptional(key)
    }

    /// The consoles a folder of this emulator holds games for: what its
    /// group says, else the console it is named after, else all of them.
    /// None when it may hold several platforms' and stays the emulator's.
    func consoleKeys(for directory: MediaDirectoryConfig) -> [String] {
        if let key = directory.group.flatMap(folderGroups.consoleKey) { return [key] }
        guard ownFolders == nil else { return [] }
        let name = (directory.path as NSString).lastPathComponent
        let named = consoles.filter {
            name.caseInsensitiveCompare($0.key) == .orderedSame || name.caseInsensitiveCompare($0.title) == .orderedSame
        }
        return (named.isEmpty ? consoles : named).map(\.key)
    }

    /// Every backend, in the order pickers show them.
    static let all: [EmulatorBackend] = [
        .mame, .pcsx2, .duckStation, .rpcs3, .retroArch, .dosboxStaging, .dolphin, .libretro,
    ]

    static func backend(id: String) -> EmulatorBackend? {
        all.first { $0.id == id }
    }
}
