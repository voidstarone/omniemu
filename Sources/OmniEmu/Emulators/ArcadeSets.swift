import Foundation

/// What one version of MAME knows about its machines, and which files are
/// games by it. The same for a MAME the user installed and the built-in one.
struct ArcadeSets: Sendable {
    var machines: [String: MachineMetadata] = [:]
    /// Genre by set name.
    var categories: [String: String] = [:]

    /// The set a file is. "hotd(1).zip" is a browser re-download of "hotd";
    /// the real set name is looked up so the entry shows proper metadata.
    func machine(fileName: String) -> MachineMetadata? {
        machines[fileName] ?? GameDefinition.duplicateStripped(fileName).flatMap { machines[$0] }
    }

    /// Whether an arcade rom zip is a game to list. BIOS sets and sets MAME
    /// will not run are support files, as are zips `-listxml` has no
    /// machine for: those are device roms (namco51, qsound_hle, ...),
    /// which MAME lists only as devices. Without a machine list at all
    /// (the dump failed) every zip lists, so nothing playable vanishes.
    static func isPlayable(_ machine: MachineMetadata?, machinesKnown: Bool) -> Bool {
        guard let machine else { return !machinesKnown }
        return !machine.isBios && machine.runnable
    }

    func isPlayable(_ machine: MachineMetadata?) -> Bool {
        Self.isPlayable(machine, machinesKnown: !machines.isEmpty)
    }

    func facts(of machine: MachineMetadata) -> GameFacts {
        GameFacts(
            title: machine.description,
            year: machine.year,
            publisher: machine.manufacturer,
            genre: categories[machine.name] ?? machine.category,
            players: machine.players,
            coinSwitches: machine.coins,
            isLightGun: machine.lightgun,
            cloneOf: machine.cloneOf,
            cloneOfTitle: machine.cloneOf.flatMap { machines[$0]?.description },
            controls: machine.controls,
            buttons: machine.buttons
        )
    }
}

/// Somewhere to learn about arcade machines from.
protocol ArcadeSetsSource: Sendable {
    /// Without machines when it cannot tell now.
    func sets() async -> ArcadeSets
}

/// Asks the built-in player's MAME, once it is downloaded.
struct CoreArcadeSetsImpl: ArcadeSetsSource {
    let core: URL
    let files: FileReading
    /// Both set up to ask `core`.
    let metadata: MAMEMetadataStore
    let catver: MAMECatverStore

    func sets() async -> ArcadeSets {
        guard await BackgroundDiskWork.value({ files.fileExists(atPath: core.path) }) else { return ArcadeSets() }
        let machines = await withCheckedContinuation { continuation in
            Task { @MainActor in metadata.loadMachines { continuation.resume(returning: $0) } }
        }
        guard !machines.isEmpty else { return ArcadeSets() }
        let categories = await withCheckedContinuation { continuation in
            Task { @MainActor in catver.loadCategories { continuation.resume(returning: $0) } }
        }
        return ArcadeSets(machines: machines, categories: categories)
    }
}

/// What some MAME told when it was last asked: while the built-in one is on
/// its way, or if it never comes.
struct StoredArcadeSetsImpl: ArcadeSetsSource {
    let cacheDirectory: URL
    let files: FileReading

    func sets() async -> ArcadeSets {
        await BackgroundDiskWork.value { read() }
    }

    private func read() -> ArcadeSets {
        for list in MAMEMetadataStore.machineLists(in: cacheDirectory, files: files) {
            guard let machines: [MachineMetadata] = decode(list.file), !machines.isEmpty else { continue }
            let categories: [String: String]? = decode(MAMECatverStore.cacheFile(version: list.version, in: cacheDirectory))
            return ArcadeSets(
                machines: Dictionary(machines.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first }),
                categories: categories ?? [:]
            )
        }
        return ArcadeSets()
    }

    private func decode<Value: Decodable>(_ file: URL) -> Value? {
        (try? files.readData(from: file)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }
}

/// Lists arcade games for the built-in player as MAME does.
struct ArcadeGameScannerImpl: ConsoleGameScanning {
    /// Who scans, for the log.
    let label: String
    let mediaScanner: MediaScanning
    /// The first that knows any machines counts.
    let sources: [ArcadeSetsSource]

    func games(in directories: [MediaDirectoryConfig], isWanted: @escaping @Sendable (ScannedMedia) -> Bool) async -> [ConsoleGame] {
        let files = await BackgroundDiskWork.value {
            mediaScanner.scan(
                directories: directories, extensions: ["zip"], label: label, directoryKind: "rom", subfolders: .none
            ).filter(isWanted)
        }
        guard !files.isEmpty else { return [] }
        var sets = ArcadeSets()
        for source in sources where sets.machines.isEmpty { sets = await source.sets() }
        return files.compactMap { game($0, sets: sets) }
    }

    private func game(_ media: ScannedMedia, sets: ArcadeSets) -> ConsoleGame? {
        let machine = sets.machine(fileName: media.name)
        guard sets.isPlayable(machine) else { return nil }
        let name = machine?.name ?? GameDefinition.duplicateStripped(media.name) ?? media.name
        let facts = machine.map(sets.facts)
        return ConsoleGame(media: media, title: facts?.title ?? name, serial: nil, setName: name, facts: facts)
    }
}

/// Runs the MAME inside the built-in player's core as if it were a program:
/// requests name the core as the executable. The player opens the core, so
/// that a crash takes nothing else down.
struct CoreMAMERunnerImpl: ProcessRunner {
    let player: String
    let runner: ProcessRunner

    private static let topics = ["-version": "version", "-listxml": "machines"]

    func run(_ request: ProcessRequest) throws -> ProcessResult {
        guard request.arguments.count == 1, let topic = Self.topics[request.arguments[0]] else {
            throw ProcessRunnerError.launchFailed(
                executable: request.executable, reason: "the core cannot answer \(request.arguments.joined(separator: " "))"
            )
        }
        var asked = request
        asked.executable = player
        asked.arguments = ["--core", request.executable, "--ask", topic]
        return try runner.run(asked)
    }
}
