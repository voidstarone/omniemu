import Foundation

/// Finds the installed emulators and builds a config entry for each. How
/// one is found, and where it keeps the folders of the user's games, is its
/// backend's `EmulatorDetection`.
enum EmulatorDetector {
    /// Config entries for every detected emulator under `home`, in the order
    /// pickers show them, then the ones that ship inside Mamer.
    static func detect(
        fs: FileSystem, home: URL, application: URL, backends: [EmulatorBackend] = EmulatorBackend.all
    ) -> [EmulatorConfig] {
        backends.compactMap { config(for: $0, fs: fs, home: home) }
            + backends.compactMap { bundledConfig(for: $0, application: application, fs: fs) }
    }

    /// The entry for one emulator; nil when it is not installed.
    static func config(for backend: EmulatorBackend, fs: FileSystem, home: URL) -> EmulatorConfig? {
        backend.detection?.find(EmulatorDetection.Place(fs: fs, home: home)).map { config(for: backend, $0) }
    }

    /// The entry for an executable the user chose; nil for an emulator that
    /// cannot be set up that way.
    static func config(for backend: EmulatorBackend, executable: String) -> EmulatorConfig? {
        backend.detection?.installation.map { config(for: backend, $0(executable)) }
    }

    private static func config(
        for backend: EmulatorBackend, _ installation: EmulatorDetection.Installation
    ) -> EmulatorConfig {
        EmulatorConfig(
            id: backend.id,
            displayName: backend.displayName,
            executable: installation.executable,
            mediaDirectories: uniquePaths(installation.gameFolders).map { MediaDirectoryConfig(path: $0) },
            artworkDirectories: [],
            extraArgs: installation.extraArgs,
            lightgunExtraArgs: installation.lightgunExtraArgs
        )
    }

    private static func bundledConfig(for backend: EmulatorBackend, application: URL, fs: FileSystem) -> EmulatorConfig? {
        guard let executable = backend.executable(in: application),
              EmulatorDetection.isExecutable(executable, fs: fs) else { return nil }
        return EmulatorConfig(id: backend.id, displayName: backend.displayName, executable: executable)
    }

    private static func uniquePaths(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }
}

/// PCSX2.ini section parser: `[RecentIso]` with `FilenameN=<path>` lines.
enum PCSX2RecentIsoParser {
    nonisolated static func directoryPaths(_ text: String) -> [String] {
        var paths: [String] = []
        var inSection = false
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inSection = line == "[RecentIso]"
                continue
            }
            guard inSection else { continue }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
            guard key.hasPrefix("Filename") else { continue }
            let value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { continue }
            paths.append(URL(fileURLWithPath: value).deletingLastPathComponent().path)
        }
        return paths
    }
}

/// DuckStation settings.ini `[GameList]` section: Paths and RecursivePaths,
/// written either as repeated keys or "|"-joined lists.
enum DuckStationGameListParser {
    nonisolated static func directoryPaths(_ text: String) -> [String] {
        var paths: [String] = []
        var inSection = false
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inSection = line == "[GameList]"
                continue
            }
            guard inSection else { continue }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
            guard key == "Paths" || key == "RecursivePaths" else { continue }
            let value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            for path in value.split(separator: "|") {
                let trimmed = path.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    paths.append(trimmed)
                }
            }
        }
        return paths
    }
}

/// RPCS3 games.yml: `SERIAL: /path/to/gamefolder-or-iso` lines. Folder
/// entries yield their parent (the library root); .iso entries yield the
/// grandparent, since discs live one level down in per-game folders.
enum RPCS3GamesYMLParser {
    nonisolated static func libraryDirectories(_ text: String) -> [String] {
        var paths: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("---") else { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, value.hasPrefix("/") else { continue }
            let url = URL(fileURLWithPath: value)
            if url.pathExtension.isEmpty {
                paths.append(url.deletingLastPathComponent().path)
            } else {
                paths.append(url.deletingLastPathComponent().deletingLastPathComponent().path)
            }
        }
        return paths
    }
}

/// Dolphin.ini `[General]`: `ISOPaths = <count>` and one `ISOPathN =
/// <path>` line per game directory. Lines past the count are leftovers of
/// removed directories.
enum DolphinConfigParser {
    nonisolated static func directoryPaths(_ text: String) -> [String] {
        var values: [String: String] = [:]
        for line in INISectionEditor.body(ofSection: "General", in: text) ?? [] {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            values[key] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        let paths = values.compactMap { key, path -> (index: Int, path: String)? in
            guard key.hasPrefix("ISOPath"), let index = Int(key.dropFirst("ISOPath".count)) else { return nil }
            return (index, path)
        }
        let count = values["ISOPaths"].flatMap { Int($0) } ?? 0
        return paths
            .filter { (0 ..< max(0, count)).contains($0.index) && $0.path.hasPrefix("/") }
            .sorted { $0.index < $1.index }
            .map(\.path)
    }
}
