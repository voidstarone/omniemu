import Foundation

/// The BIOS files the user gave OmniEmu for each console, in the consoles'
/// support folders. Blocks on disk I/O.
protocol ConsoleSupportStoring: Sendable {
    /// Keeps copies of `found`, unless they are there already. Files that
    /// go by the same name but differ are both kept.
    func keep(_ found: [RecognizedFirmware], of consoleKey: String) throws
    func folder(of consoleKey: String) -> URL
}

struct ConsoleSupportStoreImpl: ConsoleSupportStoring {
    let storage: ConsoleStorage
    let files: FileSystem & FileDescribing & FileRelocating & FilePartReading

    func folder(of consoleKey: String) -> URL { storage.support(of: consoleKey) }

    func keep(_ found: [RecognizedFirmware], of consoleKey: String) throws {
        try BIOSFolderCopying(files: files).copy(found, to: folder(of: consoleKey)) { firmware, url in
            // What is known by size alone is found again by any name.
            firmware.isFallback && firmware.size != nil
                ? url.lastPathComponent : (firmware.fileName as NSString).lastPathComponent
        }
    }
}

/// Copies BIOS files without ever replacing one.
struct BIOSFolderCopying {
    let files: FileSystem & FileDescribing & FileRelocating & FilePartReading

    func copy(_ found: [RecognizedFirmware], to folder: URL, naming: (LibretroFirmware, URL) -> String) throws {
        guard !found.isEmpty else { return }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for item in found {
            let name = naming(item.firmware, item.url)
            if item.firmware.isFolder {
                // A folder by that name is the same software.
                guard !files.fileExists(atPath: folder.appendingPathComponent(name, isDirectory: true).path) else { continue }
            } else if try holds(item.url, in: folder) {
                continue
            }
            let free = FreeName.first(for: name) { files.fileExists(atPath: folder.appendingPathComponent($0, isDirectory: false).path) }
            let partial = folder.appendingPathComponent(".\(free).partial", isDirectory: false)
            try? files.removeItem(at: partial)
            do {
                try files.copyItem(at: item.url, to: partial)
                try files.moveItem(at: partial, to: folder.appendingPathComponent(free, isDirectory: false))
            } catch {
                try? files.removeItem(at: partial)
                throw error
            }
        }
    }

    private func holds(_ file: URL, in folder: URL) throws -> Bool {
        let comparison = FileComparison(files: files)
        return try files.describeContents(of: folder).contains { try $0.isRegularFile && comparison.isSame($0.url, file) }
    }
}

/// Adds the console's support folder to where the built-in player's BIOS
/// files come from, and keeps what the user picks there.
struct ConsoleFirmwareStoreImpl: LibretroFirmwareStore {
    let player: LibretroFirmwareStore
    let support: ConsoleSupportStoring

    func isReady(_ system: LibretroSystem) -> Bool { player.isReady(system) }
    func isReady(_ system: LibretroSystem, for region: GameRegion?) -> Bool { player.isReady(system, for: region) }
    func installed(for system: LibretroSystem) -> [LibretroFirmware] { player.installed(for: system) }

    func recognized(in picked: [URL], for system: LibretroSystem) -> [RecognizedFirmware] {
        player.recognized(in: picked, for: system)
    }

    func collect(for system: LibretroSystem, near directories: [URL]) {
        player.collect(for: system, near: [support.folder(of: system.console.key)] + directories)
    }

    func add(_ picked: [URL], for system: LibretroSystem) -> Bool {
        guard player.add(picked, for: system) else { return false }
        do {
            try support.keep(player.recognized(in: picked, for: system), of: system.console.key)
        } catch {
            NSLog("OmniEmu: cannot keep the BIOS of %@: %@", system.console.title, error.localizedDescription)
        }
        return true
    }
}

/// Where an installed emulator looks for BIOS files.
struct EmulatorBIOSFolder: Sendable {
    let consoleKey: String
    /// Its settings, below Application Support. They may name another
    /// folder than `standard`, which is relative to `root`.
    let settings: String
    let section: String
    let key: String
    let root: String
    let standard = "bios"
    /// Of the files it takes.
    let sizes: ClosedRange<Int64>
    /// Text in BIOS files of the console that no list names.
    let markers: [String]

    func url(support: URL, files: FileReading) -> URL {
        let base = support.appendingPathComponent(root, isDirectory: true)
        let text = (try? files.readData(from: support.appendingPathComponent(settings, isDirectory: false)))
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        let chosen = INISectionEditor.body(ofSection: section, in: text)?.lazy.compactMap { line -> String? in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.count == 2 && parts[0].caseInsensitiveCompare(key) == .orderedSame ? parts[1] : nil
        }.first
        let path = chosen.flatMap { $0.isEmpty ? nil : $0 } ?? standard
        return path.hasPrefix("/")
            ? URL(fileURLWithPath: path, isDirectory: true)
            : base.appendingPathComponent(path, isDirectory: true)
    }
}

/// The game a BIOS is wanted for.
struct BIOSQuery: Sendable {
    let consoleKey: String
    let region: GameRegion?
    /// The game's file, without its extension.
    let gameName: String
    /// Folders the console's games are in.
    let gameFolders: [URL]
    /// Its file type, "" for a folder; nil when no game is meant.
    var gameType: String?
}

/// What a game still needs.
struct BIOSNeed: Equatable, Sendable {
    let consoleKey: String
    let region: GameRegion?
    /// What one of the files is usually called, with its region's name.
    let examples: [String]
    let hint: String?
}

/// Sees to it that one player finds the BIOS it needs. Blocks on disk I/O.
protocol BIOSProviding: Sendable {
    /// Nil when nothing is missing. Looks in the support folder and where
    /// the player's BIOS files usually come from first.
    func need(for query: BIOSQuery) -> BIOSNeed?
    /// Takes in the BIOS files among `picked`; false when none is right.
    func add(_ picked: [URL], for query: BIOSQuery) -> Bool
}

extension BIOSNeed {
    /// - Parameter installed: what is there already; its parts are not asked for.
    init(system: LibretroSystem, region: GameRegion?, installed: [LibretroFirmware] = []) {
        let parts = Set(installed.filter { $0.fits(region) }.map(\.part))
        let listed = system.firmware.filter { !$0.isFallback && $0.fits(region) && !parts.contains($0.part) }
        var names = Set<String>()
        self.init(
            consoleKey: system.console.key,
            region: listed.contains { !$0.regions.isEmpty } ? region : nil,
            examples: listed.filter { names.insert($0.fileName).inserted }.map {
                let name = ($0.fileName as NSString).lastPathComponent
                return $0.region.map { "\(name) (\($0))" } ?? name
            },
            hint: system.firmwareHint
        )
    }
}

/// For the built-in player.
struct PlayerBIOSProviderImpl: BIOSProviding {
    let firmware: LibretroFirmwareStore

    func need(for query: BIOSQuery) -> BIOSNeed? {
        guard let system = LibretroSystem.system(forConsoleKey: query.consoleKey),
              query.gameType.map(system.needsFirmware(forType:)) ?? !system.firmware.isEmpty, !firmware.isReady(system, for: query.region) else { return nil }
        firmware.collect(for: system, near: query.gameFolders)
        return firmware.isReady(system, for: query.region)
            ? nil : BIOSNeed(system: system, region: query.region, installed: firmware.installed(for: system))
    }

    func add(_ picked: [URL], for query: BIOSQuery) -> Bool {
        guard let system = LibretroSystem.system(forConsoleKey: query.consoleKey) else { return false }
        return firmware.add(picked, for: system) && firmware.recognized(in: picked, for: system).contains { $0.firmware.fits(query.region) }
    }
}

/// For an installed emulator with a BIOS folder of its own. Any version
/// does: these emulators make do with another region's.
struct EmulatorBIOSProviderImpl: BIOSProviding {
    let place: EmulatorBIOSFolder
    /// The user's Application Support folder.
    let applicationSupport: URL
    let support: ConsoleSupportStoring
    let recognizer: LibretroFirmwareStore
    /// Where the built-in player keeps the same files.
    let playerFolder: URL
    let files: FileSystem & FileDescribing & FileRelocating & FilePartReading

    func need(for query: BIOSQuery) -> BIOSNeed? {
        guard query.consoleKey == place.consoleKey, !isReady,
              let system = LibretroSystem.system(forConsoleKey: query.consoleKey) else { return nil }
        let sources = [support.folder(of: query.consoleKey), playerFolder]
            + system.firmware.map { playerFolder.appendingPathComponent($0.fileName, isDirectory: false).deletingLastPathComponent() }
        let found = recognized(in: sources, system: system)
        install(found)
        return isReady ? nil : BIOSNeed(system: system, region: nil)
    }

    func add(_ picked: [URL], for query: BIOSQuery) -> Bool {
        guard query.consoleKey == place.consoleKey, let system = LibretroSystem.system(forConsoleKey: query.consoleKey) else {
            return false
        }
        let found = recognized(in: picked, system: system)
        guard !found.isEmpty else { return false }
        do {
            try support.keep(found, of: query.consoleKey)
        } catch {
            NSLog("OmniEmu: cannot keep the BIOS of %@: %@", system.console.title, error.localizedDescription)
        }
        install(found)
        return isReady
    }

    private var folder: URL { place.url(support: applicationSupport, files: files) }

    private var isReady: Bool {
        ((try? files.describeContents(of: folder)) ?? []).contains { $0.isRegularFile && place.sizes.contains($0.size) }
    }

    /// The listed versions, and any other with the console's own text.
    private func recognized(in places: [URL], system: LibretroSystem) -> [RecognizedFirmware] {
        let listed = recognizer.recognized(in: places, for: system)
        let known = Set(listed.map(\.url.path))
        let others = places.flatMap { place in
            (try? files.describeContents(of: place)) ?? [try? files.describe(place)].compactMap { $0 }
        }.filter { $0.isRegularFile && place.sizes.contains($0.size) && !known.contains($0.url.path) }
        return listed + others.compactMap { file in
            guard let data = try? files.readData(from: file.url) else { return nil }
            return place.markers.first { data.range(of: Data($0.utf8)) != nil }.map {
                RecognizedFirmware(
                    url: file.url,
                    firmware: LibretroFirmware(fileName: file.url.lastPathComponent, containing: $0, size: data.count)
                )
            }
        }
    }

    private func install(_ found: [RecognizedFirmware]) {
        do {
            try BIOSFolderCopying(files: files).copy(found, to: folder) { _, url in url.lastPathComponent }
        } catch {
            NSLog("OmniEmu: cannot copy a BIOS to %@: %@", folder.path, error.localizedDescription)
        }
    }
}

/// For a player that is several emulators in one.
struct AnyBIOSProviderImpl: BIOSProviding {
    let providers: [BIOSProviding]

    func need(for query: BIOSQuery) -> BIOSNeed? { providers.lazy.compactMap { $0.need(for: query) }.first }

    func add(_ picked: [URL], for query: BIOSQuery) -> Bool { providers.contains { $0.add(picked, for: query) } }
}

/// For MAME, whose Neo Geo games all need one more set in a ROM folder.
struct MAMEBIOSProviderImpl: BIOSProviding {
    private static let neoGeoKey = "neogeo"

    let support: ConsoleSupportStoring
    let recognizer: LibretroFirmwareStore
    let isNeoGeoSet: @Sendable (String) -> Bool
    let files: FileReading

    func need(for query: BIOSQuery) -> BIOSNeed? {
        guard query.consoleKey == MAMELauncher.arcadeConsoleKey, isNeoGeoSet(query.gameName),
              let system = LibretroSystem.system(forConsoleKey: Self.neoGeoKey) else { return nil }
        let folders = query.gameFolders + [Self.neoGeoKey, query.consoleKey].map(support.folder)
        let name = system.firmware.map { ($0.fileName as NSString).lastPathComponent }.first ?? ""
        let isThere = folders.contains { files.fileExists(atPath: $0.appendingPathComponent(name, isDirectory: false).path) }
        return isThere ? nil : BIOSNeed(system: system, region: nil)
    }

    func add(_ picked: [URL], for query: BIOSQuery) -> Bool {
        guard let system = LibretroSystem.system(forConsoleKey: Self.neoGeoKey) else { return false }
        let found = recognizer.recognized(in: picked, for: system)
        guard !found.isEmpty else { return false }
        return (try? support.keep(found, of: Self.neoGeoKey)) != nil
    }
}

/// The BIOS files of every console, whichever player runs it.
protocol ConsoleBIOSManaging: Sendable {
    func need(for query: BIOSQuery, emulatorID: String) -> BIOSNeed?
    func add(_ picked: [URL], for query: BIOSQuery, emulatorID: String) -> Bool
}

struct ConsoleBIOSManagerImpl: ConsoleBIOSManaging {
    /// By emulator id. Those without one need no BIOS from the user, or
    /// ask for it themselves.
    let providers: [String: BIOSProviding]

    func need(for query: BIOSQuery, emulatorID: String) -> BIOSNeed? {
        providers[emulatorID]?.need(for: query)
    }

    func add(_ picked: [URL], for query: BIOSQuery, emulatorID: String) -> Bool {
        providers[emulatorID]?.add(picked, for: query) ?? false
    }
}
