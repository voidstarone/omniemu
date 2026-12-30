import Foundation

/// One platform the user plays ("PlayStation") and where its games are.
/// Which emulator runs them is a separate setting
/// (`AppConfig.consoleEmulators`), so changing it moves no folders.
struct PlatformConfig: Codable, Hashable, Sendable {
    /// Console key, as in `ConsoleCatalog`; MAME software lists the catalog
    /// does not know go by their own name.
    var key: String
    /// Folders the user added. They keep whatever layout they have.
    var gameDirectories: [String]
    /// Whether OmniEmu's own folder (`ConsoleStorage`) is one of the
    /// platform's game folders. Not kept as a path, so that removing it
    /// holds when the storage folder moves. True for configs from before.
    var usesDefaultFolder: Bool
    var artworkDirectories: [String]
    /// Games on network drives are copied to this Mac to be played.
    /// Get Info can say otherwise for single games.
    var copiesRemoteGames: Bool
    /// Whether the library shows the platform and its games; its Consoles view
    /// lists them all. Hidden ones keep their settings and go on being scanned.
    var isShown: Bool

    init(key: String, gameDirectories: [String] = [], usesDefaultFolder: Bool = true, artworkDirectories: [String] = [], copiesRemoteGames: Bool = false, isShown: Bool = true) {
        self.key = key
        self.usesDefaultFolder = usesDefaultFolder
        self.gameDirectories = gameDirectories
        self.artworkDirectories = artworkDirectories
        self.copiesRemoteGames = copiesRemoteGames
        self.isShown = isShown
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        gameDirectories = try container.decodeIfPresent([String].self, forKey: .gameDirectories) ?? []
        usesDefaultFolder = try container.decodeIfPresent(Bool.self, forKey: .usesDefaultFolder) ?? true
        artworkDirectories = try container.decodeIfPresent([String].self, forKey: .artworkDirectories) ?? []
        copiesRemoteGames = try container.decodeIfPresent(Bool.self, forKey: .copiesRemoteGames) ?? false
        isShown = try container.decodeIfPresent(Bool.self, forKey: .isShown) ?? true
    }

    var console: ConsoleCatalog.Console { ConsoleCatalog.console(forKey: key) }

    /// Every folder to look for games in. The user's come first, so that of
    /// two copies of a game theirs goes on being the one that is listed.
    func gameFolders(in storage: ConsoleStorage?) -> [String] {
        guard usesDefaultFolder, let own = storage?.games(of: key).path, !gameDirectories.contains(own) else {
            return gameDirectories
        }
        return gameDirectories + [own]
    }

    /// Takes over an edited list of `gameFolders`. OmniEmu's own is told apart
    /// by its path.
    mutating func setGameFolders(_ folders: [String], in storage: ConsoleStorage?) {
        let own = storage?.games(of: key).path
        if let own { usesDefaultFolder = folders.contains(own) }
        gameDirectories = folders.filter { $0 != own }
    }
}

extension AppConfig {
    /// Whether a platform's games are copied off network drives.
    func copiesRemoteGames(ofConsole key: String) -> Bool {
        needsLocalGames(ofConsole: key) || localGames.copiesAll || platforms.first { $0.key == key }?.copiesRemoteGames ?? false
    }

    /// Whether they are copied whatever the user chose.
    func needsLocalGames(ofConsole key: String) -> Bool {
        LibretroSystem.needsLocalGames(ofConsole: key, runBy: emulatorSelection.emulatorID(for: key))
    }

    /// The same for one game, with what Get Info says about it.
    func copiesRemoteGame(ofConsole key: String, own: Bool?) -> Bool {
        needsLocalGames(ofConsole: key) || own ?? copiesRemoteGames(ofConsole: key)
    }

    /// Keys of the platforms the library shows: set up and not hidden.
    var shownConsoles: Set<String> { Set(platforms.filter(\.isShown).map(\.key)) }
}

/// Moves the folders of emulators to the platforms they hold games for:
/// for configs from before platforms existed, and for emulators detection
/// finds, whose own settings name game folders.
struct PlatformFolderAdoption {
    private(set) var platforms: [PlatformConfig]
    /// Emulator id by console key. An emulator that ran a console's games
    /// without being its usual one is picked, so it goes on doing so.
    private(set) var picks: [String: String]

    init(platforms: [PlatformConfig], picks: [String: String]) {
        self.platforms = platforms
        self.picks = picks
    }

    /// Lists the consoles `emulator` runs as platforms and takes its
    /// folders over. Folders no one platform can own stay with it. Returns
    /// the emulator with what it keeps.
    mutating func adopt(_ emulator: EmulatorConfig) -> EmulatorConfig {
        guard let backend = EmulatorBackend.backend(id: emulator.id) else { return emulator }
        for console in backend.consoles where backend.platformsFromStart?.contains(console.key) ?? true {
            update(console.key) { _ in }
        }
        var kept = emulator
        kept.mediaDirectories = []
        var filled: [String] = []
        for directory in emulator.mediaDirectories where !directory.path.isEmpty {
            let keys = backend.consoleKeys(for: directory)
            if keys.isEmpty { kept.mediaDirectories.append(directory) }
            for key in keys {
                update(key) { Self.append(directory.path, to: &$0.gameDirectories) }
                filled.append(key)
                if picks[key] == nil, backend.ownFolders == nil, backend.isOptional(key) {
                    picks[key] = emulator.id
                }
            }
        }
        guard backend.ownFolders == nil else { return kept }
        kept.artworkDirectories = []
        for key in filled.isEmpty ? backend.consoles.map(\.key) : filled {
            update(key) { platform in
                emulator.artworkDirectories.forEach { Self.append($0, to: &platform.artworkDirectories) }
            }
        }
        return kept
    }

    private mutating func update(_ key: String, _ change: (inout PlatformConfig) -> Void) {
        if let index = platforms.firstIndex(where: { $0.key == key }) {
            change(&platforms[index])
        } else {
            var platform = PlatformConfig(key: key)
            change(&platform)
            platforms.append(platform)
        }
    }

    private static func append(_ path: String, to paths: inout [String]) {
        if !paths.contains(path) { paths.append(path) }
    }
}

extension AppConfig {
    /// Adopts the folders of the emulators `isNew` accepts.
    mutating func adoptFolders(where isNew: (EmulatorConfig) -> Bool = { _ in true }) {
        var adoption = PlatformFolderAdoption(platforms: platforms, picks: consoleEmulators)
        emulators = emulators.map { isNew($0) ? adoption.adopt($0) : $0 }
        platforms = adoption.platforms
        consoleEmulators = adoption.picks
    }

    /// Runs `installed` from now on. An emulator already set up keeps its
    /// name, folders and arguments; only the program changes.
    mutating func use(_ installed: EmulatorConfig) {
        disabledEmulatorIDs.removeAll { $0 == installed.id }
        if let index = emulators.firstIndex(where: { $0.id == installed.id }) {
            emulators[index].executable = installed.executable
        } else {
            emulators.append(installed)
            adoptFolders { $0.id == installed.id }
        }
    }

    /// Which of the configured emulators runs which platform.
    var emulatorSelection: ConsoleEmulatorSelection {
        ConsoleEmulatorSelection(picks: consoleEmulators, emulators: emulators, platforms: platforms)
    }

    /// OmniEmu's own folders for the consoles.
    var storage: ConsoleStorage { ConsoleStorage(paths: paths) }

    /// The emulators with the folders the user chose for the platforms they
    /// run.
    var emulatorsWithPlatformFolders: [EmulatorConfig] {
        let selection = emulatorSelection
        return emulators.map(selection.addingPlatformFolders(to:))
    }
}

/// An emulator as config.plist holds it. The plain folder keys list every
/// folder it scans, as they did before platforms existed, so an older OmniEmu
/// still finds its games; the own-folder keys hold what is really its own.
struct StoredEmulator: Codable {
    /// With every folder it scans.
    let complete: EmulatorConfig
    /// With its own folders alone.
    let own: EmulatorConfig

    private enum CodingKeys: String, CodingKey {
        case ownMediaDirectories
        case ownArtworkDirectories
    }

    init(own: EmulatorConfig, complete: EmulatorConfig) {
        self.own = own
        self.complete = complete
    }

    init(from decoder: Decoder) throws {
        var complete = try EmulatorConfig(from: decoder)
        // An emulator that ships with OmniEmu is wherever the running OmniEmu
        // is, so its path is filled in on reading and left out on writing.
        let application = try ConfigSurroundings.of(decoder).application
        if let bundled = EmulatorBackend.backend(id: complete.id)?.executable(in: application) {
            complete.executable = bundled
        }
        self.complete = complete
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var own = complete
        own.mediaDirectories = try container.decodeIfPresent([MediaDirectoryConfig].self, forKey: .ownMediaDirectories) ?? []
        own.artworkDirectories = try container.decodeIfPresent([String].self, forKey: .ownArtworkDirectories) ?? []
        self.own = own
    }

    func encode(to encoder: Encoder) throws {
        var complete = complete
        if EmulatorBackend.backend(id: complete.id)?.bundledExecutable != nil { complete.executable = "" }
        try complete.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(own.mediaDirectories, forKey: .ownMediaDirectories)
        try container.encode(own.artworkDirectories, forKey: .ownArtworkDirectories)
    }
}
