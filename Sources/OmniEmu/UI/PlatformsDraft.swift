import Foundation

/// The text fields of a platform's Emulator tab. Each case owns how its
/// text reads from and writes to an `EmulatorConfig`, so the view
/// dispatches on the field's identifier instead of scanning fields.
enum EmulatorDetailField: String, CaseIterable {
    case displayName
    case executable
    case extraArgs
    case lightgunArgs

    /// The text the field shows for an emulator.
    func text(for emulator: EmulatorConfig) -> String {
        switch self {
        case .displayName: return emulator.displayName
        case .executable: return emulator.executable
        case .extraArgs: return PreferencesModel.formatArguments(emulator.extraArgs)
        case .lightgunArgs: return PreferencesModel.formatArguments(emulator.lightgunExtraArgs)
        }
    }

    /// Writes the field's live text into the emulator.
    func apply(_ text: String, to emulator: inout EmulatorConfig) {
        switch self {
        case .displayName: emulator.displayName = text
        case .executable: emulator.executable = text
        case .extraArgs: emulator.extraArgs = PreferencesModel.parseArguments(text)
        case .lightgunArgs: emulator.lightgunExtraArgs = PreferencesModel.parseArguments(text)
        }
    }

    /// The text the field should show once editing ends, when it differs
    /// from what was typed: the executable path has "~" expanded.
    func committedText(for text: String) -> String? {
        guard self == .executable else { return nil }
        let expanded = PreferencesModel.expandPath(text)
        guard !expanded.isEmpty, expanded != text else { return nil }
        return expanded
    }
}

/// An emulator the Emulator tab offers for a platform.
struct EmulatorOption: Equatable {
    let id: String
    let displayName: String
    /// False for one OmniEmu supports but has no settings for yet.
    let isSetUp: Bool
}

/// What the Platforms tab edits: the platforms, which emulator runs each,
/// and the emulators themselves. AppKit-free, so the editing rules are unit
/// tested without a window.
@MainActor
final class PlatformsDraft {
    /// The running OmniEmu.app, which some emulators ship inside.
    private let application: URL
    private(set) var platforms: [PlatformConfig] = []
    private(set) var emulators: [EmulatorConfig] = []
    /// The user's picks, emulator id by console key. Picks that do not hold
    /// now are kept: their emulator may come back.
    private(set) var picks: [String: String] = [:]
    private(set) var selectedKey: String?
    /// Where each platform's default game folder is.
    private(set) var storage: ConsoleStorage?
    /// The Directories tab has every platform's games copied.
    var copiesAllRemoteGames = false
    /// What the consoles are called; the platforms are listed by name.
    var consoleNames: ConsoleNames {
        didSet { platforms = sorted(platforms) }
    }

    init(application: URL, consoleNames: ConsoleNames = .standard) {
        self.application = application
        self.consoleNames = consoleNames
    }

    func title(of platform: PlatformConfig) -> String { consoleNames.name(of: platform.console) }

    /// Platform table column identifiers.
    enum Column: String {
        case shown
        case platform
        case emulator
        case folders
    }

    func load(
        platforms: [PlatformConfig], emulators: [EmulatorConfig], picks: [String: String], storage: ConsoleStorage? = nil
    ) {
        self.storage = storage
        self.platforms = sorted(platforms)
        self.emulators = emulators
        self.picks = picks
        if !rows.contains(where: { $0.key == selectedKey }) { selectedKey = rows.first?.key }
    }

    private func sorted(_ platforms: [PlatformConfig]) -> [PlatformConfig] {
        platforms.sorted { title(of: $0).localizedStandardCompare(title(of: $1)) == .orderedAscending }
    }

    private var selection: ConsoleEmulatorSelection {
        ConsoleEmulatorSelection(picks: picks, emulators: emulators, platforms: platforms)
    }

    // MARK: - Platforms

    var selectedIndex: Int? { platforms.firstIndex { $0.key == selectedKey } }
    var selectedPlatform: PlatformConfig? { selectedIndex.map { platforms[$0] } }

    /// What the table lists: the platforms, then the consoles that are not
    /// among them yet, which ticking adds.
    var rows: [ConsoleCatalog.Console] {
        platforms.map { consoleNames.naming($0.console) } + addableConsoles
    }

    var selectedRow: Int? { rows.firstIndex { $0.key == selectedKey } }

    /// Selects a row; an out-of-range one clears the selection.
    func select(row: Int) {
        let rows = rows
        selectedKey = rows.indices.contains(row) ? rows[row].key : nil
    }

    /// Consoles that can still be added, by title.
    var addableConsoles: [ConsoleCatalog.Console] {
        ConsoleCatalog.all
            .filter { console in !platforms.contains { $0.key == console.key } }
            .map(consoleNames.naming)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Adds a platform, or finds the one already there, and selects it.
    /// `name` is a console key or the name of a MAME software list; false
    /// when blank.
    @discardableResult
    func addPlatform(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty else { return false }
        let key = ConsoleCatalog.isKnown(name) ? name : ConsoleCatalog.console(forMAMESoftwareList: name)?.key ?? name
        if !platforms.contains(where: { $0.key == key }) {
            platforms = sorted(platforms + [PlatformConfig(key: key)])
        }
        selectedKey = key
        return true
    }

    /// Whether the library shows a row's platform.
    func isShown(row: Int) -> Bool {
        platforms.indices.contains(row) && platforms[row].isShown
    }

    func setShown(_ isShown: Bool, row: Int) {
        if platforms.indices.contains(row) {
            platforms[row].isShown = isShown
        } else if isShown, rows.indices.contains(row) {
            addPlatform(rows[row].key)
        }
    }

    /// The text of a cell; nil for the checkbox.
    func value(row: Int, column: String) -> String? {
        let rows = rows
        guard rows.indices.contains(row), let column = Column(rawValue: column) else { return nil }
        let console = rows[row]
        switch column {
        case .shown: return nil
        case .platform: return console.title
        case .emulator: return emulator(running: console.key)?.displayName ?? String(localized: "None")
        case .folders:
            return platforms.indices.contains(row) ? String(platforms[row].gameFolders(in: storage).count) : ""
        }
    }

    // MARK: - Folders of the selected platform

    /// With the default folder, while the platform has it.
    var gameDirectories: [String] {
        get { selectedPlatform?.gameFolders(in: storage) ?? [] }
        set { selectedIndex.map { platforms[$0].setGameFolders(newValue, in: storage) } }
    }

    /// The default game folder of the selected platform, listed or not.
    var defaultGameDirectory: String? {
        selectedKey.flatMap { storage?.games(of: $0).path }
    }

    /// Whether the default folder was removed and can be put back.
    var canRestoreDefaultFolder: Bool {
        defaultGameDirectory != nil && selectedPlatform?.usesDefaultFolder == false
    }

    func restoreDefaultFolder() {
        selectedIndex.map { platforms[$0].usesDefaultFolder = true }
    }

    var copiesRemoteGames: Bool {
        get { needsLocalGames || copiesAllRemoteGames || selectedPlatform?.copiesRemoteGames ?? false }
        set { selectedIndex.map { platforms[$0].copiesRemoteGames = newValue } }
    }

    /// Why they are copied whatever is chosen for the platform; nil when
    /// that counts.
    var copyingLock: String? {
        if needsLocalGames { return GameInfoText.needsLocalGames }
        return copiesAllRemoteGames ? String(localized: "Every game on a network drive is copied. Directories has the setting.") : nil
    }

    /// Whether they are copied whatever the user chooses.
    var needsLocalGames: Bool {
        selectedKey.map { LibretroSystem.needsLocalGames(ofConsole: $0, runBy: selection.emulatorID(for: $0)) } ?? false
    }

    // MARK: - Emulator of the selected platform

    private func emulator(running key: String) -> EmulatorConfig? {
        selection.emulatorID(for: key).flatMap { id in emulators.first { $0.id == id } }
    }

    /// The emulators that run one of the platforms or have game folders of
    /// their own. The others are only set up: nothing depends on them.
    var emulatorsInUse: [EmulatorConfig] {
        let selection = selection
        let running = Set(platforms.compactMap { selection.emulatorID(for: $0.key) })
        return emulators.filter { running.contains($0.id) || !$0.mediaDirectories.isEmpty }
    }

    /// The emulator that runs the selected platform.
    var currentEmulator: EmulatorConfig? {
        selectedKey.flatMap(emulator(running:))
    }

    var currentBackend: EmulatorBackend? {
        currentEmulator.flatMap { EmulatorBackend.backend(id: $0.id) }
    }

    /// The pick for the selected platform, while it holds.
    var currentPick: String? { selectedKey.flatMap { selection.picks[$0] } }

    /// The emulator the selected platform runs in without a pick.
    var automaticEmulator: EmulatorConfig? {
        selectedKey.flatMap { selection.defaultEmulatorID(for: $0) }.flatMap { id in emulators.first { $0.id == id } }
    }

    /// Every emulator able to run the selected platform, those set up first.
    var emulatorOptions: [EmulatorOption] {
        guard let key = selectedKey else { return [] }
        let options = EmulatorBackend.all.filter { $0.canRun(key) }.map { backend in
            let emulator = emulators.first { $0.id == backend.id }
            return EmulatorOption(
                id: backend.id,
                displayName: emulator?.displayName ?? backend.displayName,
                isSetUp: emulator != nil
            )
        }
        return options.filter(\.isSetUp) + options.filter { !$0.isSetUp }
    }

    /// Picks an emulator for the selected platform; nil goes back to the
    /// automatic one. One that is not set up yet is added; its executable is
    /// left for the user to choose unless it ships with OmniEmu.
    func pickEmulator(_ id: String?) {
        guard let key = selectedKey else { return }
        picks[key] = id
        guard let id, !emulators.contains(where: { $0.id == id }) else { return }
        emulators.append(EmulatorConfig(
            id: id,
            displayName: PreferencesModel.backendDisplayName(id),
            executable: EmulatorBackend.backend(id: id)?.executable(in: application) ?? ""
        ))
    }

    /// Has the built-in player run the selected platform, where it can.
    func pickBuiltInPlayer() {
        guard let key = selectedKey,
              let player = EmulatorBackend.all.first(where: { $0.precedence == .builtIn && $0.canRun(key) }) else { return }
        pickEmulator(player.id)
    }

    /// Changes the selected platform's emulator, for every platform it runs.
    func updateCurrentEmulator(_ change: (inout EmulatorConfig) -> Void) {
        guard let id = currentEmulator?.id, let index = emulators.firstIndex(where: { $0.id == id }) else { return }
        change(&emulators[index])
    }

    /// Forgets the selected platform's emulator and the picks for it.
    func removeCurrentEmulator() {
        guard let id = currentEmulator?.id else { return }
        emulators.removeAll { $0.id == id }
        picks = picks.filter { $0.value != id }
    }

    /// Titles of the platforms the current emulator runs.
    var platformsOfCurrentEmulator: [String] {
        guard let id = currentEmulator?.id else { return [] }
        let selection = selection
        return platforms.filter { selection.emulatorID(for: $0.key) == id }.map(title(of:))
    }

    /// The current emulator's own folders. A folder keeps its group hint.
    var ownDirectories: [String] {
        get { currentEmulator?.mediaDirectories.map(\.path) ?? [] }
        set {
            updateCurrentEmulator { emulator in
                let old = emulator.mediaDirectories
                emulator.mediaDirectories = newValue.map { path in
                    old.first { $0.path == path } ?? MediaDirectoryConfig(path: path)
                }
            }
        }
    }

    /// What the choice of emulator means for the selected platform's games.
    var emulatorExplanation: String {
        guard let platform = selectedPlatform else { return "" }
        let title = title(of: platform)
        guard let emulator = currentEmulator, let backend = currentBackend else {
            return String(localized: "No emulator runs \(title) games yet. Choose one to list and play them.")
        }
        let name = emulator.displayName
        if !backend.scansPlatformFolders {
            return String(localized: "\(name) lists the \(title) games in its playlists. It does not use the folders in the Games tab.")
        }
        if currentPick != nil {
            return String(localized: "\(name) runs the games in this platform's folders. \(title) games of other emulators are not listed.")
        }
        let others = emulators.filter { other in
            EmulatorBackend.backend(id: other.id)?.unlistedConsoles.contains { $0.key == platform.key } ?? false
        }.map(\.displayName)
        let runs = String(localized: "\(name) runs the games in this platform's folders.")
        guard !others.isEmpty else { return runs }
        let names = others.joined(separator: ", ")
        return runs + " " + String(localized: "\(title) games in the playlists of \(names) are listed too.")
    }
}
