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
    private var machineCache: [String: MachineMetadata]?
    private var softwareCache: [String: [String: SoftwareMetadata]] = [:]

    init(executable: String, paths: AppPaths = .defaultPaths(), fs: FileSystem = DefaultFileSystem()) {
        self.executable = executable
        self.paths = paths
        self.fs = fs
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
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result = Self.loadMachinesSync(executable: exe, cacheDirectory: cacheDir, fs: fs)
            Task { @MainActor in
                if let result, !result.isEmpty {
                    self.machineCache = result
                }
                completion(result ?? [:])
            }
        }
    }

    /// Runs `mame -listxml` once, caches the parsed subset, and returns it.
    /// Blocking; call off the main thread.
    nonisolated static func loadMachinesSync(executable: String, cacheDirectory: URL, fs: FileSystem) -> [String: MachineMetadata]? {
        NSLog("MAMEMetadataStore: loadMachinesSync start, exe=%@", executable)
        let version = mameVersion(executable: executable)
        NSLog("MAMEMetadataStore: mame version %@", version)
        let cacheURL = cacheDirectory.appendingPathComponent("machines-\(version)-v3.json")

        if let cached = try? fs.readData(from: cacheURL),
           let dict = try? JSONDecoder().decode([MachineMetadata].self, from: cached),
           !dict.isEmpty {
            return Dictionary(uniqueKeysWithValues: dict.map { ($0.name, $0) })
        }

        let xmlURL = cacheDirectory.appendingPathComponent("machines-\(version).xml")
        let xmlExists = fs.fileExists(atPath: xmlURL.path)
        if xmlExists || runMAME(executable: executable, args: ["-listxml"], output: xmlURL, fs: fs) {
            let parser = MachinesParserDelegate()
            // listxml is ~320 MB for modern MAME; stream it instead of
            // loading the whole document into memory.
            if let stream = InputStream(url: xmlURL) {
                let xml = XMLParser(stream: stream)
                xml.delegate = parser
                xml.parse()
            }
            let list = parser.results.values.sorted { $0.name < $1.name }
            try? fs.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            if !list.isEmpty, let data = try? JSONEncoder().encode(list) {
                try? fs.writeData(data, to: cacheURL, options: .atomic)
            }
            // Raw xml is huge; the json subset is all we need afterwards.
            try? fs.removeItem(at: xmlURL)
            guard !list.isEmpty else {
                NSLog("MAMEMetadataStore: no machines parsed from %@", xmlURL.path)
                return nil
            }
            return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
        }
        return nil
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
        DispatchQueue.global(qos: .userInitiated).async {
            var results: [String: [String: SoftwareMetadata]] = [:]
            for machine in missing {
                results[machine] = Self.loadSoftwareSync(executable: exe, machine: machine, cacheDirectory: cacheDir, fs: fs)
            }
            Task { @MainActor in
                for (key, value) in results where !value.isEmpty {
                    self.softwareCache[key] = value
                }
                completion(self.softwareCache)
            }
        }
    }

    nonisolated static func loadSoftwareSync(executable: String, machine: String, cacheDirectory: URL, fs: FileSystem) -> [String: SoftwareMetadata] {
        let version = mameVersion(executable: executable)
        let cacheURL = cacheDirectory.appendingPathComponent("software-\(version)-\(machine)-v2.json")

        if let cached = try? fs.readData(from: cacheURL),
           let list = try? JSONDecoder().decode([SoftwareMetadata].self, from: cached) {
            return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
        }

        let xmlURL = cacheDirectory.appendingPathComponent("software-\(version)-\(machine).xml")
        if runMAME(executable: executable, args: [machine, "-listsoftware"], output: xmlURL, fs: fs) {
            let parser = SoftwareParserDelegate()
            if let stream = InputStream(url: xmlURL) {
                let xml = XMLParser(stream: stream)
                xml.delegate = parser
                xml.parse()
            }
            let list = parser.results.values.sorted { $0.name < $1.name }
            try? fs.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            if !list.isEmpty, let data = try? JSONEncoder().encode(list) {
                try? fs.writeData(data, to: cacheURL, options: .atomic)
            }
            try? fs.removeItem(at: xmlURL)
            return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
        }
        return [:]
    }

    // MARK: - Helpers

    private nonisolated static func mameVersion(executable: String) -> String {
        let pipe = Pipe()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = ["-version"]
        p.standardOutput = pipe
        do {
            try p.run()
        } catch {
            NSLog("MAMEMetadataStore: failed to run %@: %@", executable, error.localizedDescription)
            return "unknown"
        }
        p.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        // "0.289 (unknown)" or similar on the first line.
        return text.components(separatedBy: .newlines).first?.components(separatedBy: " ").first ?? "unknown"
    }

    private nonisolated static func runMAME(executable: String, args: [String], output: URL, fs: FileSystem) -> Bool {
        // Pipe-drain stdout; FileHandle(forWritingAtPath:) needs a
        // pre-existing file and silently returns nil otherwise.
        let pipe = Pipe()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            NSLog("MAMEMetadataStore: failed to run %@: %@", executable, error.localizedDescription)
            return false
        }
        let outData = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, !outData.isEmpty else { return false }
        do {
            try fs.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fs.writeData(outData, to: output, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - XML parsing (background thread, self-contained)

private final class MachinesParserDelegate: NSObject, XMLParserDelegate {
    var results: [String: MachineMetadata] = [:]
    private var currentName: String?
    private var currentDescription: String?
    private var currentYear: String?
    private var currentManufacturer: String?
    private var currentSourceFile: String?
    private var currentCloneOf: String?
    private var currentCategory: String?
    private var currentRunnable: Bool = true
    private var isDevice: Bool = false
    private var inMachine: Bool = false
    private var currentControls: Set<String> = []
    private var currentButtons = 0
    private var isBios: Bool = false
    private var textBuffer: String = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        textBuffer = ""
        if elementName == "machine", let name = attributeDict["name"] {
            inMachine = true
            currentName = name
            currentDescription = nil
            currentYear = nil
            currentManufacturer = nil
            currentSourceFile = attributeDict["sourcefile"]
            currentCloneOf = attributeDict["cloneof"]
            currentCategory = attributeDict["category"]
            currentRunnable = attributeDict["runnable"] != "no"
            isDevice = attributeDict["isdevice"] == "yes"
            currentControls = []
            currentButtons = 0
            isBios = attributeDict["isbios"] == "yes"
        } else if elementName == "input", inMachine {
            if let buttons = attributeDict["buttons"], let count = Int(buttons), count > currentButtons {
                currentButtons = count
            }
        } else if elementName == "control", inMachine {
            // type may be a comma-separated list, e.g. "stick,lightgun".
            let types = (attributeDict["type"] ?? "").split(separator: ",")
            for type in types {
                let trimmed = type.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    currentControls.insert(trimmed)
                }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inMachine {
            textBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inMachine else { return }
        let text = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "description": currentDescription = text
        case "year": currentYear = text
        case "manufacturer": currentManufacturer = text
        case "machine":
            if !isDevice, let name = currentName {
                results[name] = MachineMetadata(
                    name: name,
                    description: currentDescription ?? name,
                    year: currentYear,
                    manufacturer: currentManufacturer,
                    sourceFile: currentSourceFile,
                    runnable: currentRunnable,
                    lightgun: currentControls.contains("lightgun"),
                    isBios: isBios,
                    cloneOf: currentCloneOf,
                    category: currentCategory,
                    controls: currentControls.sorted(),
                    buttons: currentButtons
                )
            }
            inMachine = false
            currentName = nil
        default: break
        }
    }
}

private final class SoftwareParserDelegate: NSObject, XMLParserDelegate {
    var results: [String: SoftwareMetadata] = [:]
    private var currentName: String?
    private var currentDescription: String?
    private var currentYear: String?
    private var currentPublisher: String?
    private var currentCloneOf: String?
    private var inSoftware: Bool = false
    private var textBuffer: String = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        textBuffer = ""
        if elementName == "software", let name = attributeDict["name"] {
            inSoftware = true
            currentName = name
            currentDescription = nil
            currentYear = nil
            currentPublisher = nil
            currentCloneOf = attributeDict["cloneof"]
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSoftware {
            textBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inSoftware else { return }
        let text = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "description": currentDescription = text
        case "year": currentYear = text
        case "publisher": currentPublisher = text
        case "software":
            if let name = currentName {
                results[name] = SoftwareMetadata(
                    name: name,
                    description: currentDescription ?? name,
                    year: currentYear,
                    publisher: currentPublisher,
                    cloneOf: currentCloneOf
                )
            }
            inSoftware = false
            currentName = nil
        default: break
        }
    }
}
