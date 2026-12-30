import Foundation

/// Metadata for one arcade machine from `mame -listxml`.
struct MachineMetadata: Codable, Sendable {
    let name: String
    let description: String
    let year: String?
    let manufacturer: String?
    let sourceFile: String?
    let runnable: Bool
    /// True when the machine declares a lightgun control in its input ports.
    let lightgun: Bool
    /// True when the machine is a BIOS rom set (not a playable game).
    let isBios: Bool
    /// Parent machine name for clones; nil for originals.
    let cloneOf: String?
    /// MAME category attribute ("Fighter / Versus"); nil when absent.
    let category: String?
    /// Control types declared by the machine ("joy8way", "dial", ...).
    let controls: [String]
    /// Highest input button count; used for fight-pad detection.
    let buttons: Int
    /// Most players the machine takes; nil when MAME gives none.
    let players: Int?
    /// How many coin switches it has; nil when MAME says nothing of its inputs.
    let coins: Int?
}

/// Metadata for one software-list entry from `mame <machine> -listsoftware`.
struct SoftwareMetadata: Codable, Sendable {
    let name: String
    let description: String
    let year: String?
    let publisher: String?
    /// Parent software name for clones; nil for originals.
    let cloneOf: String?
}

/// Fetches and caches MAME metadata: the full machine list from `mame -listxml`
/// and per-machine software lists from `mame <machine> -listsoftware`.
/// All heavy work (process spawn, XML parsing) happens off the main thread;
/// completions are delivered on the main actor.
@MainActor
final class MAMEMetadataStore {
    private let executable: String
    private let paths: AppPaths
    private let fs: FileSystem
    private let runner: ProcessRunner
    private let versionResolver: MAMEVersionResolver
    private var machineCache: [String: MachineMetadata]?
    private var softwareCache: [String: [String: SoftwareMetadata]] = [:]

    /// A full `-listxml` on a cold disk takes a while; anything beyond
    /// this is a wedged MAME.
    nonisolated static let dumpTimeout: TimeInterval = 180

    /// Stores that share a `versionResolver` probe the version once.
    init(
        executable: String,
        paths: AppPaths,
        fs: FileSystem,
        runner: ProcessRunner,
        versionResolver: MAMEVersionResolver
    ) {
        self.executable = executable
        self.paths = paths
        self.fs = fs
        self.runner = runner
        self.versionResolver = versionResolver
    }

    var cacheDirectory: URL { paths.cacheDirectory }

    // MARK: - Machines

    func loadMachines(completion: @escaping @MainActor ([String: MachineMetadata]) -> Void) {
        if let machineCache {
            completion(machineCache)
            return
        }
        let exe = executable
        let fs = fs
        let cacheDir = cacheDirectory
        let runner = runner
        let versionResolver = versionResolver
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result = Self.loadMachinesSync(
                executable: exe,
                version: versionResolver.version(executable: exe),
                cacheDirectory: cacheDir,
                fs: fs,
                runner: runner
            )
            Task { @MainActor in
                if let result, !result.isEmpty {
                    self.machineCache = result
                }
                completion(result ?? [:])
            }
        }
    }

    /// Runs `mame -listxml` once, caches the parsed subset, and returns it.
    /// A nil `version` (MAME could not report one) skips the disk cache in
    /// both directions: results of an unidentified binary must not be
    /// shared under a common key. Blocking; call off the main thread.
    nonisolated static func loadMachinesSync(
        executable: String,
        version: String?,
        cacheDirectory: URL,
        fs: FileSystem,
        runner: ProcessRunner
    ) -> [String: MachineMetadata]? {
        NSLog("MAMEMetadataStore: loadMachinesSync start, exe=%@, version=%@", executable, version ?? "(undetermined)")
        // v4: MAME >= 0.280-ish moved buttons onto <control> and split
        // joy8way into type="joy" ways="8"; v3 caches lost both.
        // v5: the player count.
        // v6: the coin switches.
        let cacheURL = version.map {
            cacheDirectory.appendingPathComponent(listPrefix + $0 + listSuffix, isDirectory: false)
        }

        if let cacheURL,
           let cached = try? fs.readData(from: cacheURL),
           let list = try? JSONDecoder().decode([MachineMetadata].self, from: cached),
           !list.isEmpty {
            NSLog("MAMEMetadataStore: machine cache hit (%d machines)", list.count)
            return keyedByName(list, name: \.name)
        }

        let xmlURL = cacheDirectory.appendingPathComponent("machines-\(version ?? unversionedStamp).xml")
        // A dump left behind by an interrupted run of the same version is
        // reused; an unversioned one never is.
        let reusableDump = version != nil && fs.fileExists(atPath: xmlURL.path)
        guard reusableDump || runMAME(executable: executable, args: ["-listxml"], output: xmlURL, fs: fs, runner: runner) else {
            return nil
        }
        let list = InputStream(url: xmlURL).flatMap { MAMEListXMLParser.parseMachines(from: $0) } ?? []
        store(list, at: cacheURL, removingDump: xmlURL, fs: fs)
        guard !list.isEmpty else {
            NSLog("MAMEMetadataStore: no machines parsed from %@", xmlURL.path)
            return nil
        }
        return keyedByName(list, name: \.name)
    }

    private nonisolated static let listPrefix = "machines-"
    private nonisolated static let listSuffix = "-v6.json"

    /// The machine lists already made, the newest version first. Blocking.
    nonisolated static func machineLists(in directory: URL, files: FileReading) -> [(version: String, file: URL)] {
        ((try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [])) ?? [])
            .map { (name: $0.lastPathComponent, file: $0) }
            .filter { $0.name.hasPrefix(listPrefix) && $0.name.hasSuffix(listSuffix) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
            .map { (String($0.name.dropFirst(listPrefix.count).dropLast(listSuffix.count)), $0.file) }
    }

    // MARK: - Software lists

    func loadSoftware(machines: Set<String>, completion: @escaping @MainActor ([String: [String: SoftwareMetadata]]) -> Void) {
        let missing = machines.filter { softwareCache[$0] == nil }
        guard !missing.isEmpty else {
            completion(softwareCache)
            return
        }
        let exe = executable
        let fs = fs
        let cacheDir = cacheDirectory
        let runner = runner
        let versionResolver = versionResolver
        DispatchQueue.global(qos: .userInitiated).async {
            // Resolved once per store, not once per machine or per call.
            let version = versionResolver.version(executable: exe)
            var results: [String: [String: SoftwareMetadata]] = [:]
            for machine in missing {
                results[machine] = Self.loadSoftwareSync(
                    executable: exe,
                    machine: machine,
                    version: version,
                    cacheDirectory: cacheDir,
                    fs: fs,
                    runner: runner
                )
            }
            Task { @MainActor in
                for (key, value) in results where !value.isEmpty {
                    self.softwareCache[key] = value
                }
                completion(self.softwareCache)
            }
        }
    }

    /// A nil `version` skips the disk cache, as in `loadMachinesSync`.
    nonisolated static func loadSoftwareSync(
        executable: String,
        machine: String,
        version: String?,
        cacheDirectory: URL,
        fs: FileSystem,
        runner: ProcessRunner
    ) -> [String: SoftwareMetadata] {
        let cacheURL = version.map { cacheDirectory.appendingPathComponent("software-\($0)-\(machine)-v2.json") }

        if let cacheURL,
           let cached = try? fs.readData(from: cacheURL),
           let list = try? JSONDecoder().decode([SoftwareMetadata].self, from: cached) {
            return keyedByName(list, name: \.name)
        }

        let xmlURL = cacheDirectory.appendingPathComponent("software-\(version ?? unversionedStamp)-\(machine).xml")
        guard runMAME(executable: executable, args: [machine, "-listsoftware"], output: xmlURL, fs: fs, runner: runner) else {
            return [:]
        }
        let list = InputStream(url: xmlURL).flatMap { MAMEListXMLParser.parseSoftware(from: $0) } ?? []
        store(list, at: cacheURL, removingDump: xmlURL, fs: fs)
        return keyedByName(list, name: \.name)
    }

    // MARK: - Helpers

    /// File-name stamp for the transient XML dump of a MAME whose version
    /// is undetermined. Never used for a cache file.
    private nonisolated static let unversionedStamp = "unversioned"

    private nonisolated static func keyedByName<T>(_ list: [T], name: (T) -> String) -> [String: T] {
        Dictionary(list.map { (name($0), $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Writes the parsed subset to the cache and removes the raw dump.
    /// Only a successful, non-empty parse may become the cache: a truncated
    /// or malformed dump must never replace a usable one.
    private nonisolated static func store<T: Encodable>(_ list: [T], at cacheURL: URL?, removingDump xmlURL: URL, fs: FileSystem) {
        if let cacheURL, !list.isEmpty, let data = try? JSONEncoder().encode(list) {
            try? fs.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fs.writeData(data, to: cacheURL, options: .atomic)
        }
        // Raw xml is huge; the json subset is all we need afterwards.
        try? fs.removeItem(at: xmlURL)
    }

    /// Runs MAME with stdout streamed to `output` (a full listxml is
    /// ~320 MB and must never be buffered in memory). True only when MAME
    /// exited cleanly before the deadline and wrote something; any failure
    /// removes the partial dump.
    private nonisolated static func runMAME(
        executable: String,
        args: [String],
        output: URL,
        fs: FileSystem,
        runner: ProcessRunner,
        timeout: TimeInterval = dumpTimeout
    ) -> Bool {
        let request = ProcessRequest(executable: executable, arguments: args, output: .file(output), timeout: timeout)
        do {
            let result = try runner.run(request)
            if result.timedOut {
                NSLog("MAMEMetadataStore: %@ did not finish within %.0f seconds; terminated", executable, timeout)
            }
            guard result.succeeded, result.outputByteCount > 0 else {
                try? fs.removeItem(at: output)
                return false
            }
            return true
        } catch {
            NSLog("MAMEMetadataStore: %@", error.localizedDescription)
            try? fs.removeItem(at: output)
            return false
        }
    }
}
