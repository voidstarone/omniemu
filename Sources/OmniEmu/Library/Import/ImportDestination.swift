import Foundation

/// A folder a dropped game can go to.
struct ImportFolder: Equatable, Sendable {
    let url: URL
    let isDefault: Bool
    let isRemote: Bool
}

/// Where a console's dropped games go.
enum ImportDestination: Equatable, Sendable {
    case folder(ImportFolder)
    /// The user says which: there are several, or the only one is on a
    /// network share, which OmniEmu never writes to unasked.
    case choice([ImportFolder])
    /// None that is connected right now.
    case unavailable([URL])
}

/// Decides where dropped games go. Blocks on disk I/O.
protocol ImportDestinationFinding: Sendable {
    func destination(for platform: PlatformConfig, storage: ConsoleStorage) -> ImportDestination
}

struct ImportDestinationFinderImpl: ImportDestinationFinding {
    let files: FileReading
    let isRemote: @Sendable (URL) -> Bool

    func destination(for platform: PlatformConfig, storage: ConsoleStorage) -> ImportDestination {
        let own = storage.games(of: platform.key)
        let folders = platform.gameFolders(in: storage).map { path in
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            let isDefault = url.path == own.path
            // The default folder is made when it is first needed.
            return ImportFolder(url: url, isDefault: isDefault, isRemote: isRemote(isDefault ? storage.root : url))
        }
        // With no folder left, the default one comes back.
        let candidates = folders.isEmpty ? [ImportFolder(url: own, isDefault: true, isRemote: isRemote(storage.root))] : folders
        let connected = candidates.filter { files.isDirectory(atPath: ($0.isDefault ? storage.root : $0.url).path) }
        if let own = connected.first(where: \.isDefault), !own.isRemote { return .folder(own) }
        guard let first = connected.first else { return .unavailable(candidates.map(\.url)) }
        // A folder that is only offline still is one of several.
        return candidates.count == 1 && !first.isRemote ? .folder(first) : .choice(connected)
    }
}

/// Which emulator runs a dropped game.
enum ImportRunner: Equatable, Sendable {
    /// `picks` when the console had none and has to get this one.
    case emulator(id: String, picks: Bool)
    case choice([String])
    /// None that is set up plays the console from a folder.
    case none
}

extension ConsoleEmulatorSelection {
    func runner(for consoleKey: String) -> ImportRunner {
        let able = backends(ableToRun: consoleKey).map(\.id)
        if let id = emulatorID(for: consoleKey), able.contains(id) { return .emulator(id: id, picks: false) }
        guard let first = able.first else { return .none }
        return able.count == 1 ? .emulator(id: first, picks: true) : .choice(able)
    }
}

extension EmulatorBackend {
    /// The type to store a dropped file under for the emulator to list it:
    /// nil for its own. False when it plays neither.
    func storedType(of game: DroppedGame, console: String) -> (isPlayable: Bool, fileType: String?) {
        let rule = imports(for: console)
        if rule.action(for: game.url, isDirectory: game.isFolder) == .add { return (true, nil) }
        guard let type = game.detected.fileType, !game.isFolder, rule.extensions.contains(type) else { return (false, nil) }
        return (true, type)
    }

    /// Where the emulator goes by a game's file name.
    func keepsNames(of consoleKey: String) -> Bool {
        listsSets || setConsoleKeys.contains(consoleKey) || LibretroSystem.system(forConsoleKey: consoleKey)?.usesROMSets == true
    }
}

extension AppConfig {
    /// Takes in what storing a dropped game settled: the console is listed,
    /// has the default folder back when it had none, and an emulator. A hidden
    /// one shows again, or the game would seem lost.
    mutating func settle(console key: String, usesDefaultFolder: Bool, emulatorID: String?) {
        if !platforms.contains(where: { $0.key == key }) {
            platforms.append(PlatformConfig(key: key, usesDefaultFolder: usesDefaultFolder))
        } else if usesDefaultFolder, let index = platforms.firstIndex(where: { $0.key == key }) {
            platforms[index].usesDefaultFolder = true
        }
        if let index = platforms.firstIndex(where: { $0.key == key }) { platforms[index].isShown = true }
        if let emulatorID { consoleEmulators[key] = emulatorID }
    }

    /// Whether no console has a folder to find games in.
    var hasNoGameFolders: Bool {
        emulators.allSatisfy { $0.mediaDirectories.isEmpty } && platforms.allSatisfy { $0.gameFolders(in: storage).isEmpty }
    }
}
