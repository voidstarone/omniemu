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
        /// Mines the emulator's config for game directories.
        let mineDirectories: @Sendable (FileSystem) -> [String]
    }

    private static let specs: [Spec] = [
        Spec(
            id: "pcsx2",
            displayName: "PCSX2",
            appName: "PCSX2.app",
            binaryNames: ["PCSX2", "pcsx2-qt", "pcsx2"],
            developerDirectory: "pcsx2",
            extraArgs: ["-fullscreen"],
            lightgunExtraArgs: [],
            mineDirectories: { fs in
                pcsx2Directories(fs: fs)
            }
        ),
        Spec(
            id: "duckstation",
            displayName: "DuckStation",
            appName: "DuckStation.app",
            binaryNames: ["DuckStation", "duckstation-qt", "duckstation-nogui"],
            developerDirectory: "duckstation",
            extraArgs: ["-fullscreen"],
            lightgunExtraArgs: [],
            mineDirectories: { fs in
                duckStationDirectories(fs: fs)
            }
        ),
        Spec(
            id: "rpcs3",
            displayName: "RPCS3",
            appName: "rpcs3.app",
            binaryNames: ["rpcs3"],
            developerDirectory: "rpcs3",
            extraArgs: ["--no-gui"],
            lightgunExtraArgs: [],
            mineDirectories: { fs in
                rpcs3Directories(fs: fs)
            }
        ),
        Spec(
            id: "retroarch",
            displayName: "RetroArch",
            appName: "RetroArch.app",
            binaryNames: ["RetroArch", "retroarch"],
            developerDirectory: "retroarch",
            extraArgs: ["-f"],
            lightgunExtraArgs: [],
            mineDirectories: { fs in
                retroArchDirectories(fs: fs)
            }
        ),
    ]

    /// Config entries for every detected emulator, in spec order.
    static func detect(fs: FileSystem = DefaultFileSystem()) -> [EmulatorConfig] {
        specs.compactMap { spec in
            guard let executable = executable(for: spec, fs: fs) else { return nil }
            return EmulatorConfig(
                id: spec.id,
                displayName: spec.displayName,
                executable: executable,
                mediaDirectories: uniquePaths(spec.mineDirectories(fs)).map { MediaDirectoryConfig(path: $0) },
                artworkDirectories: [],
                extraArgs: spec.extraArgs,
                lightgunExtraArgs: spec.lightgunExtraArgs
            )
        }
    }

    // MARK: - MAME

    /// MAME in the standard application folders (any "mame*.app" bundle) or
    /// a Homebrew install. Returns nil when no binary is found. Detection
    /// is generic: no specific version or install layout is hard-coded.
    static func mameConfig(fs: FileSystem = DefaultFileSystem()) -> EmulatorConfig? {
        for candidate in mameCandidates(fs: fs) where isExecutableFile(candidate.path, fs: fs) {
            return mameConfig(executable: candidate.path, fs: fs)
        }
        return nil
    }

    private static func mameCandidates(fs: FileSystem) -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var urls: [URL] = []

        for root in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] {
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
            id: "mame",
            displayName: "MAME",
            executable: executable,
            mediaDirectories: [MediaDirectoryConfig(path: mameDir.appendingPathComponent("roms").path)],
            artworkDirectories: [],
            extraArgs: ["-artwork_crop", "-fallback_artwork", "mamer-fallback"],
            lightgunExtraArgs: ["-lightgun"]
        )
    }

    private static func executable(for spec: Spec, fs: FileSystem) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var roots: [URL] = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        if let developerDirectory = spec.developerDirectory {
            roots.append(home.appendingPathComponent("Developer/\(developerDirectory)"))
        }
        // A developer directory holds the binaries directly; the app folders
        // hold them under Contents/MacOS.
        let bundles = roots.filter { $0.lastPathComponent != spec.developerDirectory }

        for root in bundles {
            let bundle = root.appendingPathComponent(spec.appName)
            for name in spec.binaryNames {
                let binary = bundle.appendingPathComponent("Contents/MacOS/\(name)")
                if isExecutableFile(binary.path, fs: fs) {
                    return binary.path
                }
            }
        }
        if let developerDirectory = spec.developerDirectory {
            let dir = home.appendingPathComponent("Developer/\(developerDirectory)")
            for name in spec.binaryNames {
                let binary = dir.appendingPathComponent(name)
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

    private static func supportFile(_ path: String, fs: FileSystem) -> String? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(path)")
        guard let data = try? fs.readData(from: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// PCSX2.ini `[RecentIso]` section: the directories the user's disc
    /// images actually live in.
    private static func pcsx2Directories(fs: FileSystem) -> [String] {
        guard let text = supportFile("PCSX2/inis/PCSX2.ini", fs: fs) else { return [] }
        return PCSX2RecentIsoParser.directoryPaths(text)
    }

    private static func duckStationDirectories(fs: FileSystem) -> [String] {
        guard let text = supportFile("DuckStation/settings.ini", fs: fs) else { return [] }
        return DuckStationGameListParser.directoryPaths(text)
    }

    private static func rpcs3Directories(fs: FileSystem) -> [String] {
        guard let text = supportFile("rpcs3/games.yml", fs: fs) else { return [] }
        return RPCS3GamesYMLParser.libraryDirectories(text)
    }

    /// RetroArch playlists live in the standard support directory; no config
    /// file lists them. The path is returned even before it exists so
    /// playlists made later are picked up on the next scan.
    private static func retroArchDirectories(fs: FileSystem) -> [String] {
        let url = FileManager.default.homeDirectoryForCurrentUser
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
