import Foundation

/// A console the user picked an emulator for, as that emulator sees it.
struct PickedConsole: Equatable, Sendable {
    let key: String
    /// Emulators made for this console alone; what was dragged in for them
    /// comes along.
    let sourceEmulatorIDs: [String]
}

/// Which emulator runs which console, and so scans the platform's folders.
/// A console with a pick lists that emulator's games only. One without runs
/// in the emulator with the first `precedence` of those that need no picking,
/// and also lists the games only other emulators find (RetroArch's playlists). Knows
/// emulators by their descriptors alone.
struct ConsoleEmulatorSelection: Sendable {
    /// The picks that hold, emulator id by console key. A pick whose
    /// emulator is gone, or cannot run the console, does not.
    let picks: [String: String]
    private let platforms: [PlatformConfig]
    private let storage: ConsoleStorage?
    private let sources: [Source]

    /// One set-up emulator and what it runs.
    private struct Source: Sendable {
        let id: String
        let backend: EmulatorBackend
    }

    static let automatic = ConsoleEmulatorSelection(picks: [:], emulators: [])

    /// - Parameter storage: OmniEmu's own folders; nil leaves them out.
    init(
        picks: [String: String],
        emulators: [EmulatorConfig],
        platforms: [PlatformConfig] = [],
        storage: ConsoleStorage? = nil,
        backends: [EmulatorBackend] = EmulatorBackend.all
    ) {
        let sources = emulators.compactMap { config in
            backends.first { $0.id == config.id }.map { Source(id: config.id, backend: $0) }
        }
        self.sources = sources
        self.platforms = platforms
        self.storage = storage
        self.picks = picks.filter { key, emulatorID in
            sources.contains { $0.id == emulatorID && $0.backend.canRun(key) }
        }
    }

    /// The emulator that runs a console nobody was picked for.
    func defaultEmulatorID(for consoleKey: String) -> String? {
        // The first of several with the same precedence.
        sources.filter { $0.backend.runsByDefault(consoleKey) }
            .min { $0.backend.precedence < $1.backend.precedence }?.id
    }

    /// The set-up emulators that can run a console's games from a folder.
    func backends(ableToRun consoleKey: String) -> [EmulatorBackend] {
        sources.map(\.backend).filter { $0.scansPlatformFolders && $0.canRun(consoleKey) }
    }

    /// The emulator that runs a platform's games; nil when it needs a pick.
    func emulatorID(for consoleKey: String) -> String? {
        picks[consoleKey] ?? defaultEmulatorID(for: consoleKey)
    }

    /// Keys of the consoles `emulatorID` runs, picked or not.
    func consoleKeys(runBy emulatorID: String) -> [String] {
        guard let backend = sources.first(where: { $0.id == emulatorID })?.backend else { return [] }
        return (backend.consoles + backend.optionalConsoles.map(\.console)).map(\.key).filter { self.emulatorID(for: $0) == emulatorID }
    }

    /// `config` with the folders of the platforms it runs before its own.
    func addingPlatformFolders(to config: EmulatorConfig) -> EmulatorConfig {
        guard let backend = sources.first(where: { $0.id == config.id })?.backend else { return config }
        var result = config
        let run = platforms.filter { emulatorID(for: $0.key) == config.id }
        if backend.scansPlatformFolders {
            let directories = run.flatMap { platform in
                platform.gameFolders(in: storage).map {
                    MediaDirectoryConfig(path: $0, group: backend.folderGroups.group(platform.key))
                }
            }
            result.mediaDirectories = Self.unique(directories + config.mediaDirectories)
        }
        let listed = platforms.filter { finds(consoleKey: $0.key, emulatorID: config.id, backend: backend) }
        result.artworkDirectories = Self.unique(config.artworkDirectories + listed.flatMap(\.artworkDirectories))
        return result
    }

    private static func unique<Element: Hashable>(_ elements: [Element]) -> [Element] {
        var seen = Set<Element>()
        return elements.filter { seen.insert($0).inserted }
    }

    /// Whether the library lists `emulatorID`'s games for a console.
    func lists(consoleKey: String, emulatorID: String) -> Bool {
        picks[consoleKey].map { $0 == emulatorID } ?? true
    }

    /// The emulators whose scans find games for a console.
    func emulatorIDs(findingGamesFor consoleKey: String) -> Set<String> {
        Set(sources.filter { finds(consoleKey: consoleKey, emulatorID: $0.id, backend: $0.backend) }.map(\.id))
    }

    private func finds(consoleKey: String, emulatorID: String, backend: EmulatorBackend) -> Bool {
        lists(consoleKey: consoleKey, emulatorID: emulatorID)
            && (backend.runsUnpicked(consoleKey) || picks[consoleKey] == emulatorID)
    }

    /// The consoles picked for `emulatorID`, ordered by key.
    func pickedConsoles(for emulatorID: String) -> [PickedConsole] {
        picks.filter { $0.value == emulatorID }.keys.sorted().map { key in
            let dedicated = sources.filter { $0.id != emulatorID && $0.backend.consoles.map(\.key) == [key] }
            return PickedConsole(key: key, sourceEmulatorIDs: dedicated.map(\.id))
        }
    }

    /// The platforms some emulator runs, for the sidebar.
    var runnablePlatforms: [ConsoleCatalog.Console] {
        platforms.filter { emulatorID(for: $0.key) != nil }.map(\.console)
    }

    /// What dragging `url` into the library does for `emulatorID`; nil when
    /// it does not take it, or when all its consoles went to others.
    func importAction(for url: URL, isDirectory: Bool, emulatorID: String) -> MediaImportAction? {
        guard let backend = sources.first(where: { $0.id == emulatorID })?.backend
                ?? EmulatorBackend.backend(id: emulatorID) else { return nil }
        let isListed = backend.consoles.isEmpty
            || backend.consoles.contains { lists(consoleKey: $0.key, emulatorID: emulatorID) }
        var rule = isListed ? backend.imports : .none
        for (key, own) in backend.consoleImports where lists(consoleKey: key, emulatorID: emulatorID) {
            rule = rule.merging(own)
        }
        for optional in backend.optionalConsoles where picks[optional.console.key] == emulatorID {
            rule = rule.merging(optional.imports)
        }
        return rule.action(for: url, isDirectory: isDirectory)
    }

    /// Changes with the picks and the platforms' folders, so the library
    /// rescans at the launch after either was edited. OmniEmu's own folder
    /// counts only where it was removed: a library stored before there was
    /// one stays valid. Stays the same
    /// between launches (Swift's own hashes do not); 0 without any.
    var fingerprint: Int {
        let picked = picks.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let folders = platforms.filter { !$0.gameDirectories.isEmpty || !$0.usesDefaultFolder }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)\($0.usesDefaultFolder ? "" : "!"):\($0.gameDirectories.joined(separator: "|"))" }
        let text = (picked + folders).joined(separator: ";")
        guard !text.isEmpty else { return 0 }
        return Int(text.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 })
    }
}
