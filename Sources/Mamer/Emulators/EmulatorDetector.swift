import Foundation

/// Finds installed console emulators and builds a config entry for each.
/// Detection probes the standard application folders (/Applications,
/// ~/Applications) and bare directory installs (~/Developer/<name>), then
/// mines the emulator's own config files for the user's game directories:
///
/// - PCSX2: `~/Library/Application Support/PCSX2/inis/PCSX2.ini`
///   (`[RecentIso]` entries)
/// - DuckStation: `~/Library/Application Support/DuckStation/settings.ini`
///   (`[GameList]` Paths/RecursivePaths)
/// - RPCS3: `~/Library/Application Support/rpcs3/config/games.yml`
///   (game folder entries)
/// - DOSBox Staging: no config file lists game folders; the user adds
///   them in Preferences.
/// - Dolphin: `~/Library/Application Support/Dolphin/Config/Dolphin.ini`
///   (`[General]` ISOPath entries)
/// - Built-in player: ships inside Mamer; the user adds game folders in
///   Preferences.
enum EmulatorDetector {
    private struct Spec: Sendable {
        let id: String
        let displayName: String
        /// App bundle name in the Applications folders, e.g. "PCSX2.app".
        let appName: String
        /// Executable names inside the bundle or a bare directory.
        let binaryNames: [String]
        /// Bare directory install name under ~/Developer, when supported.
        let developerDirectory: String?
        let extraArgs: [String]
        let lightgunExtraArgs: [String]
        /// Mines the emulator's config for game directories, reading the
        /// support files under the given home directory.
        let mineDirectories: @Sendable (FileSystem, URL) -> [String]
    }

    private static let specs: [Spec] = [
        Spec(
            id: BackendID.pcsx2,
            displayName: "PCSX2",
            appName: "PCSX2.app",
            binaryNames: ["PCSX2", "pcsx2-qt", "pcsx2"],
            developerDirectory: "pcsx2",
            extraArgs: ["-fullscreen"],
            lightgunExtraArgs: [],
            mineDirectories: { fs, home in
                pcsx2Directories(fs: fs, home: home)
            }
        ),
        Spec(
            id: BackendID.duckStation,
            displayName: "DuckStation",
            appName: "DuckStation.app",
            binaryNames: ["DuckStation", "duckstation-qt", "duckstation-nogui"],
            developerDirectory: "duckstation",
            extraArgs: ["-fullscreen"],
            lightgunExtraArgs: [],
            mineDirectories: { fs, home in
                duckStationDirectories(fs: fs, home: home)
            }
        ),
        Spec(
            id: BackendID.rpcs3,
            displayName: "RPCS3",
            appName: "rpcs3.app",
            binaryNames: ["rpcs3"],
            developerDirectory: "rpcs3",
            extraArgs: ["--no-gui"],
            lightgunExtraArgs: [],
            mineDirectories: { fs, home in
                rpcs3Directories(fs: fs, home: home)
            }
        ),
        Spec(
            id: BackendID.retroArch,
            displayName: "RetroArch",
            appName: "RetroArch.app",
            binaryNames: ["RetroArch", "retroarch"],
            developerDirectory: "retroarch",
            extraArgs: ["-f"],
            lightgunExtraArgs: [],
            mineDirectories: { fs, home in
                retroArchDirectories(fs: fs, home: home)
            }
        ),
        Spec(
            id: BackendID.dosboxStaging,
            displayName: "DOSBox Staging",
            appName: "DOSBox Staging.app",
            binaryNames: ["dosbox"],
            developerDirectory: "dosbox-staging",
            extraArgs: ["--fullscreen"],
            lightgunExtraArgs: [],
            mineDirectories: { _, _ in [] }
        ),
        Spec(
            id: BackendID.dolphin,
            displayName: "Dolphin",
            appName: "Dolphin.app",
            binaryNames: ["Dolphin", "dolphin-emu"],
            developerDirectory: "dolphin",
            // Batch mode shows the game only and quits with it; asking
            // before stopping would hold that up.
            extraArgs: [
                "--batch",
                "--config", "Dolphin.Display.Fullscreen=True",
                "--config", "Dolphin.Interface.ConfirmStop=False",
            ],
            lightgunExtraArgs: [],
            mineDirectories: { fs, home in
                dolphinDirectories(fs: fs, home: home)
            }
        ),
    ]

    /// The current user's home directory, the default root for every
    /// per-user lookup; detection takes it as a parameter so tests can
    /// point it at a fake home.
    static func defaultHome() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    /// Config entries for every detected emulator, in spec order, for the
    /// current user. (A separate overload rather than a defaulted `home`:
    /// callers pass `detect` around as a `(FileSystem) -> [EmulatorConfig]`
    /// function value, which default arguments cannot satisfy.)
    static func detect(fs: FileSystem = DefaultFileSystem()) -> [EmulatorConfig] {
        detect(fs: fs, home: defaultHome())
    }

    /// The player inside the running Mamer.
    static var builtInPlayer: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MamerPlayer.app/Contents/MacOS/MamerPlayer")
    }

    private static func builtInConfig(player: URL, fs: FileSystem) -> EmulatorConfig? {
        guard isExecutableFile(player.path, fs: fs) else { return nil }
        return EmulatorConfig(
            id: BackendID.libretro,
            displayName: LibretroProvider.builtInName,
            executable: player.path
        )
    }

    /// Config entries for every detected emulator under `home`, then the
    /// built-in player.
    static func detect(fs: FileSystem, home: URL, builtInPlayer: URL = builtInPlayer) -> [EmulatorConfig] {
        let installed = specs.compactMap { spec -> EmulatorConfig? in
            guard let executable = Self.executable(for: spec, fs: fs, home: home) else { return nil }
            return EmulatorConfig(
                id: spec.id,
                displayName: spec.displayName,
                executable: executable,
                mediaDirectories: uniquePaths(spec.mineDirectories(fs, home)).map { MediaDirectoryConfig(path: $0) },
                artworkDirectories: [],
                extraArgs: spec.extraArgs,
                lightgunExtraArgs: spec.lightgunExtraArgs
            )
        }
        return installed + [builtInConfig(player: builtInPlayer, fs: fs)].compactMap { $0 }
    }

    // MARK: - MAME

    /// MAME in the standard application folders (any "mame*.app" bundle) or
    /// a Homebrew install. Returns nil when no binary is found. Detection
    /// is generic: no specific version or install layout is hard-coded.
    static func mameConfig(fs: FileSystem = DefaultFileSystem()) -> EmulatorConfig? {
        mameConfig(fs: fs, home: defaultHome())
    }

    /// MAME found under `home` (and the system-wide locations).
    static func mameConfig(fs: FileSystem, home: URL) -> EmulatorConfig? {
        for candidate in mameCandidates(fs: fs, home: home) where isExecutableFile(candidate.path, fs: fs) {
            return mameConfig(executable: candidate.path, fs: fs)
        }
        return nil
    }

    private static func mameCandidates(fs: FileSystem, home: URL) -> [URL] {
        var urls: [URL] = []

        for root in applicationRoots(home: home) {
            guard let contents = try? fs.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            let bundles = contents
                .filter { url in
                    url.pathExtension.lowercased() == "app"
                        && url.deletingPathExtension().lastPathComponent.lowercased().hasPrefix("mame")
                }
                .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
            for bundle in bundles {
                urls.append(bundle.appendingPathComponent("Contents/MacOS/mame"))
            }
        }
        // Homebrew installs.
        urls.append(URL(fileURLWithPath: "/opt/homebrew/bin/mame"))
        urls.append(URL(fileURLWithPath: "/usr/local/bin/mame"))
        return urls
    }

    /// Config around a known MAME binary: its sibling roms directory is the
    /// default media source.
    static func mameConfig(executable: String, fs: FileSystem) -> EmulatorConfig {
        let mameDir = URL(fileURLWithPath: executable).deletingLastPathComponent()
        return EmulatorConfig(
            id: BackendID.mame,
            displayName: "MAME",
            executable: executable,
            mediaDirectories: [MediaDirectoryConfig(path: mameDir.appendingPathComponent("roms").path)],
            artworkDirectories: [],
            extraArgs: ["-artwork_crop", "-fallback_artwork", "mamer-fallback"],
            lightgunExtraArgs: ["-lightgun"]
        )
    }

    /// The folders holding `.app` bundles: system-wide, then per user.
    private static func applicationRoots(home: URL) -> [URL] {
        [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
    }

    private static func executable(for spec: Spec, fs: FileSystem, home: URL) -> String? {
        // Bundles keep their binaries under Contents/MacOS; a developer
        // directory (a bare build output) holds them directly.
        for root in applicationRoots(home: home) {
            let bundle = root.appendingPathComponent(spec.appName)
            for name in spec.binaryNames {
                let binary = bundle.appendingPathComponent("Contents/MacOS/\(name)")
                if isExecutableFile(binary.path, fs: fs) {
                    return binary.path
                }
            }
        }
        if let developerDirectory = spec.developerDirectory {
            let developerRoot = home.appendingPathComponent("Developer/\(developerDirectory)")
            for name in spec.binaryNames {
                let binary = developerRoot.appendingPathComponent(name)
                if isExecutableFile(binary.path, fs: fs) {
                    return binary.path
                }
            }
        }
        return nil
    }

    private static func isExecutableFile(_ path: String, fs: FileSystem) -> Bool {
        var isDir: ObjCBool = false
        guard fs.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return false }
        return fs.isExecutableFile(atPath: path)
    }

    private static func uniquePaths(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for path in paths where seen.insert(path).inserted {
            result.append(path)
        }
        return result
    }

    // MARK: - Emulator config mining

    private static func supportFile(_ path: String, fs: FileSystem, home: URL) -> String? {
        let url = home
            .appendingPathComponent("Library/Application Support/\(path)")
        guard let data = try? fs.readData(from: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// PCSX2.ini `[RecentIso]` section: the directories the user's disc
    /// images actually live in.
    private static func pcsx2Directories(fs: FileSystem, home: URL) -> [String] {
        guard let text = supportFile("PCSX2/inis/PCSX2.ini", fs: fs, home: home) else { return [] }
        return PCSX2RecentIsoParser.directoryPaths(text)
    }

    private static func duckStationDirectories(fs: FileSystem, home: URL) -> [String] {
        guard let text = supportFile("DuckStation/settings.ini", fs: fs, home: home) else { return [] }
        return DuckStationGameListParser.directoryPaths(text)
    }

    private static func rpcs3Directories(fs: FileSystem, home: URL) -> [String] {
        guard let text = supportFile("rpcs3/games.yml", fs: fs, home: home) else { return [] }
        return RPCS3GamesYMLParser.libraryDirectories(text)
    }

    private static func dolphinDirectories(fs: FileSystem, home: URL) -> [String] {
        guard let text = supportFile("Dolphin/Config/Dolphin.ini", fs: fs, home: home) else { return [] }
        return DolphinConfigParser.directoryPaths(text)
    }

    /// RetroArch playlists live in the standard support directory; no config
    /// file lists them. The path is returned even before it exists so
    /// playlists made later are picked up on the next scan.
    private static func retroArchDirectories(fs: FileSystem, home: URL) -> [String] {
        let url = home
            .appendingPathComponent("Library/Application Support/RetroArch/playlists")
        return [url.path]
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
