import Foundation

/// A console the user picked an emulator for, as that emulator sees it.
struct PickedConsole: Equatable, Sendable {
    let key: String
    /// Folders of the emulators made for this console alone, so its games
    /// need not be set up twice.
    let mediaDirectories: [MediaDirectoryConfig]
    /// Those emulators.
    let sourceEmulatorIDs: [String]
}

/// A console the user can pick an emulator for.
struct ConsoleEmulatorChoice: Equatable, Sendable {
    struct Emulator: Equatable, Sendable {
        let id: String
        let displayName: String
    }

    let console: ConsoleCatalog.Console
    let emulators: [Emulator]
    /// Some emulator runs the console without being picked.
    let runsUnpicked: Bool
}

/// Which emulator runs which console. A console without a pick lists the
/// games of every emulator that runs it by itself; one with a pick lists
/// that emulator's only. Knows emulators by their descriptors alone.
struct ConsoleEmulatorSelection: Sendable {
    /// The picks that hold, emulator id by console key. A pick whose
    /// emulator is gone, or cannot run the console, does not.
    let picks: [String: String]
    /// Every console with more than one way to go, in catalog order.
    let choices: [ConsoleEmulatorChoice]
    private let sources: [Source]

    /// One set-up emulator and what it runs.
    private struct Source: Sendable {
        let config: EmulatorConfig
        let backend: EmulatorBackend
        let configured: [String]

        func runsUnpicked(_ key: String) -> Bool {
            configured.contains(key) || backend.unlistedConsoles.contains { $0.key == key }
        }

        func isOptional(_ key: String) -> Bool {
            backend.optionalConsoles.contains { $0.console.key == key }
        }
    }

    static let automatic = ConsoleEmulatorSelection(picks: [:], emulators: [])

    init(picks: [String: String], emulators: [EmulatorConfig], backends: [EmulatorBackend] = EmulatorBackend.all) {
        let sources = emulators.compactMap { config in
            backends.first { $0.id == config.id }.map {
                Source(config: config, backend: $0, configured: $0.configuredConsoles(of: config).map(\.key))
            }
        }
        let choices = Self.consoles(of: sources).compactMap { console -> ConsoleEmulatorChoice? in
            let key = console.key
            let able = sources.filter { $0.runsUnpicked(key) || $0.isOptional(key) }
            var seen = Set<String>()
            let candidates = able
                .filter { seen.insert($0.config.id).inserted }
                .map { ConsoleEmulatorChoice.Emulator(id: $0.config.id, displayName: $0.config.displayName) }
            guard candidates.count > 1 || able.contains(where: { $0.isOptional(key) }) else { return nil }
            return ConsoleEmulatorChoice(
                console: console,
                emulators: candidates,
                runsUnpicked: able.contains { $0.runsUnpicked(key) }
            )
        }
        self.sources = sources
        self.choices = choices
        self.picks = picks.filter { key, emulatorID in
            choices.contains { $0.console.key == key && $0.emulators.contains { $0.id == emulatorID } }
        }
    }

    /// Consoles any source runs: the catalog's in its order, then others.
    private static func consoles(of sources: [Source]) -> [ConsoleCatalog.Console] {
        let able = sources.flatMap { source in
            source.backend.configuredConsoles(of: source.config)
                + source.backend.unlistedConsoles
                + source.backend.optionalConsoles.map(\.console)
        }
        let keys = Set(able.map(\.key))
        let known = ConsoleCatalog.all.filter { keys.contains($0.key) }
        var seen = Set(known.map(\.key))
        return known + able.filter { seen.insert($0.key).inserted }
    }

    /// Whether the library lists `emulatorID`'s games for a console.
    func lists(consoleKey: String, emulatorID: String) -> Bool {
        picks[consoleKey].map { $0 == emulatorID } ?? true
    }

    /// The consoles picked for `emulatorID`, ordered by key.
    func pickedConsoles(for emulatorID: String) -> [PickedConsole] {
        picks.filter { $0.value == emulatorID }.keys.sorted().map { key in
            let dedicated = sources.filter { $0.config.id != emulatorID && $0.configured == [key] }
            return PickedConsole(
                key: key,
                mediaDirectories: dedicated.flatMap(\.config.mediaDirectories),
                sourceEmulatorIDs: dedicated.map(\.config.id)
            )
        }
    }

    /// Picked consoles no emulator lists by itself, for the sidebar.
    var addedConsoles: [ConsoleCatalog.Console] {
        choices.filter { choice in
            picks[choice.console.key] != nil && !sources.contains { $0.configured.contains(choice.console.key) }
        }.map(\.console)
    }

    /// What dragging `url` into the library does for `emulatorID`; nil when
    /// it does not take it, or when all its consoles went to others.
    func importAction(for url: URL, isDirectory: Bool, emulatorID: String) -> MediaImportAction? {
        guard let backend = sources.first(where: { $0.config.id == emulatorID })?.backend
                ?? EmulatorBackend.backend(id: emulatorID) else { return nil }
        let configured = sources.filter { $0.config.id == emulatorID }.flatMap(\.configured)
        let listed = configured.filter { lists(consoleKey: $0, emulatorID: emulatorID) }
        var rule = configured.isEmpty || !listed.isEmpty ? backend.imports : .none
        for optional in backend.optionalConsoles where picks[optional.console.key] == emulatorID {
            rule.extensions.formUnion(optional.importExtensions)
        }
        return rule.action(for: url, isDirectory: isDirectory)
    }

    /// Changes with the picks and stays the same between launches (Swift's
    /// own hashes do not); 0 without any.
    var fingerprint: Int {
        guard !picks.isEmpty else { return 0 }
        let text = picks.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        let hash = text.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return Int(hash)
    }
}
