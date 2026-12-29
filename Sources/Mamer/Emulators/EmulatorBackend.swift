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
        let imports: MediaImportRule
    }

    /// Folders that belong to the emulator rather than to a platform.
    enum OwnFolders: Sendable {
        /// Preferences lists them.
        case listed(title: String, hint: String)
        /// From earlier versions, which let the user add some. Still
        /// scanned, but no longer offered.
        case kept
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
    /// Path of the executable inside Mamer.app, for an emulator that ships
    /// with it; nil for one the user installs. The full path is never
    /// saved: it moves whenever Mamer does.
    var bundledExecutable: String?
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
    /// The game databases that come with the emulator, by console key.
    var gameFacts: @MainActor @Sendable (EmulatorConfig, HostServices) -> [String: GameFactsSource] = { _, _ in [:] }

    /// The emulator's own game database, for the user to search for the
    /// entry a game should be matched to.
    var matchSource: @Sendable (EmulatorConfig, MatchSourceMeans) -> MatchSearchSource? = { _, _ in nil }

    /// How it is found on the Mac; nil for one that ships with Mamer.
    var detection: EmulatorDetection?
    /// Brings an entry saved by an older Mamer up to date; true when it
    /// changed something.
    var migrate: @Sendable (inout EmulatorConfig) -> Bool = { _ in false }
    /// Its games are sets with short names that are exact keys: clones name
    /// the set they come from, and a set's other files lie in folders named
    /// after it.
    var listsSets = false
    /// Its shortcut for the in-game menu; nil when it has no such menu.
    var menuShortcut: EmulatorMenuShortcutSource?
    /// The state it writes by itself when it quits, to continue from; nil
    /// when it has none or saves in a way of its own.
    var resumeState: ResumeStateFormat?

    /// Its BIOS folder, for an emulator that has one and needs the files.
    var biosFolder: EmulatorBIOSFolder?

    /// The executable of an emulator that ships inside `application`.
    func executable(in application: URL) -> String? {
        bundledExecutable.map { application.appendingPathComponent($0).path }
    }

    /// One that ships with Mamer is started by Mamer alone.
    var takesExtraArguments: Bool { bundledExecutable == nil }

    /// What it can play of what is dragged in for a console.
    func imports(for consoleKey: String) -> MediaImportRule {
        optionalConsoles.first { $0.console.key == consoleKey }.map { imports.merging($0.imports) } ?? imports
    }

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

    private static let setListingIDs = Set(all.filter(\.listsSets).map(\.id))

    /// Whether the emulator's games are sets (`listsSets`). Asked for every
    /// game when the library is sorted into groups.
    static func listsSets(emulatorID: String) -> Bool {
        setListingIDs.contains(emulatorID)
    }

    static func backend(id: String) -> EmulatorBackend? {
        all.first { $0.id == id }
    }
}
